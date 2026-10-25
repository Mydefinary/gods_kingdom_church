"""소셜 계정 연동(POST /auth/oauth/{provider}/link) + 소셜 첫 로그인=가입.

검증:
  ① 미인증 link → 401
  ② 로그인 사용자가 google link 성공(연결됨)
  ③ 이미 타 계정에 연결된 sub link → 409
  ⑤ 멱등: 같은 사용자가 같은 (provider, sub) 재연동 → 200 no-op
"""
import time
from contextlib import contextmanager
from unittest import mock

from app.config import get_settings
from app.main import app

CLIENT_ID = "test-web.apps.googleusercontent.com"


def _claims(**over) -> dict:
    base = {
        "aud": CLIENT_ID,
        "iss": "https://accounts.google.com",
        "exp": str(int(time.time()) + 3600),
        "email": "linker@example.com",
        "email_verified": "true",
        "sub": "google-link-sub-1",
        "name": "연동 사용자",
    }
    base.update(over)
    return base


class _Resp:
    def __init__(self, payload, status_code=200):
        self._payload = payload
        self.status_code = status_code

    def json(self):
        return self._payload


def _fake_client(payload, status_code=200):
    class _Client:
        def __init__(self, *a, **k):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, *a, **k):
            return _Resp(payload, status_code)

    return _Client


@contextmanager
def _google_enabled(client_ids=CLIENT_ID, **over):
    s = get_settings()
    enabled = s.model_copy(update={"google_oauth_client_ids": client_ids, **over})
    app.dependency_overrides[get_settings] = lambda: enabled
    try:
        yield
    finally:
        app.dependency_overrides.pop(get_settings, None)


# ① 미인증 link → 401
def test_link_requires_auth(client):
    with _google_enabled():
        r = client.post("/api/v1/auth/oauth/google/link", json={"id_token": "tok"})
    assert r.status_code == 401, r.text


# ② 로그인 사용자가 google link 성공(연결됨)
def test_link_success_connects_provider(client, make_user):
    u = make_user("연동대상")
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub="google-link-success", email="other@example.com")),
    ):
        r = client.post(
            "/api/v1/auth/oauth/google/link",
            json={"id_token": "tok"},
            headers=u["headers"],
        )
    assert r.status_code == 200, r.text
    assert r.json()["provider"] == "google"
    assert r.json()["linked"] is True

    # 이제 그 sub로 소셜 로그인하면 동일 사용자로 매핑돼야 한다(연결 확인).
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub="google-link-success", email="other@example.com")),
    ):
        r2 = client.post(
            "/api/v1/auth/oauth/google",
            json={"id_token": "tok"},
        )
    assert r2.status_code == 200, r2.text
    assert r2.json()["user"]["id"] == u["user"]["id"]


# ③ 이미 타 계정에 연결된 sub link → 409
def test_link_conflict_when_sub_belongs_to_other(client, make_user):
    owner = make_user("원주인")
    other = make_user("침입자")
    sub = "google-link-conflict"

    # owner가 먼저 그 sub를 연동.
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub=sub, email="owner-soc@example.com")),
    ):
        r = client.post(
            "/api/v1/auth/oauth/google/link",
            json={"id_token": "tok"},
            headers=owner["headers"],
        )
    assert r.status_code == 200, r.text

    # other가 같은 sub를 연동 시도 → 409.
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub=sub, email="owner-soc@example.com")),
    ):
        r2 = client.post(
            "/api/v1/auth/oauth/google/link",
            json={"id_token": "tok"},
            headers=other["headers"],
        )
    assert r2.status_code == 409, r2.text


# ⑤ 멱등: 같은 사용자가 같은 (provider, sub) 재연동 → 200 no-op
def test_link_idempotent_for_same_user(client, make_user):
    u = make_user("멱등")
    sub = "google-link-idem"
    for _ in range(2):
        with _google_enabled(), mock.patch(
            "app.services.oauth_google.httpx.AsyncClient",
            _fake_client(_claims(sub=sub, email="idem-soc@example.com")),
        ):
            r = client.post(
                "/api/v1/auth/oauth/google/link",
                json={"id_token": "tok"},
                headers=u["headers"],
            )
        assert r.status_code == 200, r.text


