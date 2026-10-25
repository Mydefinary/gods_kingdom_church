"""BL-07 Google 소셜 로그인 — tokeninfo 검증 + 계정 매핑.

tokeninfo httpx 호출을 mock해 다음을 검증한다:
  ① client_ids 미설정 → 503
  ② 유효 토큰 신규생성 + 토큰발급
  ③ 같은 email 사용자 연결
  ④ aud 불일치 → 401
  ⑤ 만료 / iss 불일치 → 401
"""
import time
from contextlib import contextmanager
from unittest import mock

import pytest

from app.config import Settings, get_settings
from app.main import app

CLIENT_ID = "test-web.apps.googleusercontent.com"


def _claims(**over) -> dict:
    base = {
        "aud": CLIENT_ID,
        "iss": "https://accounts.google.com",
        "exp": str(int(time.time()) + 3600),
        "email": "googler@example.com",
        "email_verified": "true",
        "sub": "google-sub-12345",
        "name": "구글 사용자",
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
    """get_settings 의존성을 구글 client id 설정된 Settings로 오버라이드."""
    s = get_settings()
    enabled = s.model_copy(update={"google_oauth_client_ids": client_ids, **over})
    app.dependency_overrides[get_settings] = lambda: enabled
    try:
        yield
    finally:
        app.dependency_overrides.pop(get_settings, None)


def _post(client, **body):
    return client.post("/api/v1/auth/oauth/google", json={"id_token": "tok", **body})


def test_disabled_when_no_client_ids(client):
    """client_ids 미설정 → 503 (기본 Settings는 google_oauth_client_ids 비어있음)."""
    r = _post(client)
    assert r.status_code == 503, r.text


def test_new_user_created_and_tokens_issued(client):
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient", _fake_client(_claims())
    ):
        r = _post(client)
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["access_token"] and data["refresh_token"] and data["device_id"]
    assert data["user"]["email"] == "googler@example.com"
    assert data["user"]["email_verified"] is True
    assert data["bot_conversation_id"]

    # 같은 sub로 재로그인 → 동일 사용자(중복 생성 없음)
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient", _fake_client(_claims())
    ):
        r2 = _post(client)
    assert r2.status_code == 200, r2.text
    assert r2.json()["user"]["id"] == data["user"]["id"]


def test_links_existing_email_account(client, make_user):
    """같은 email의 일반 계정이 있으면 소셜 정보를 연결(신규 생성 X)."""
    u = make_user("연결대상")
    email = u["email"]
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(email=email, sub="sub-link-999")),
    ):
        r = _post(client)
    assert r.status_code == 200, r.text
    assert r.json()["user"]["id"] == u["user"]["id"]
    assert r.json()["user"]["email_verified"] is True


def test_aud_mismatch_rejected(client):
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(aud="someone-else.apps.googleusercontent.com")),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_expired_token_rejected(client):
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(exp=str(int(time.time()) - 10))),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_iss_mismatch_rejected(client):
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(iss="https://evil.example.com")),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_email_not_verified_rejected(client):
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(email_verified="false")),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_tokeninfo_non_200_rejected(client):
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client({"error": "invalid_token"}, status_code=400),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_new_social_signup_starts_pending(client):
    """소셜 신규가입은 초대코드 없이 성공하고 승인 대기(pending)로 시작."""
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub="sub-validinv", email="validinv-social@example.com")),
    ):
        r = client.post(
            "/api/v1/auth/oauth/google",
            json={"id_token": "tok"},
        )
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["user"]["email"] == "validinv-social@example.com"
    assert data["user"]["approval_status"] == "pending"
    assert data["access_token"] and data["refresh_token"]


def test_existing_social_user_relogin(client):
    """기존 (provider, sub) 사용자 재로그인은 같은 계정으로 연결."""
    # 1) 신규 가입.
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub="sub-existing", email="existing-social@example.com")),
    ):
        r1 = client.post(
            "/api/v1/auth/oauth/google",
            json={"id_token": "tok"},
        )
    assert r1.status_code == 200, r1.text
    uid = r1.json()["user"]["id"]

    # 2) 같은 sub로 재로그인 → 성공(동일 사용자).
    with _google_enabled(), mock.patch(
        "app.services.oauth_google.httpx.AsyncClient",
        _fake_client(_claims(sub="sub-existing", email="existing-social@example.com")),
    ):
        r2 = client.post("/api/v1/auth/oauth/google", json={"id_token": "tok"})
    assert r2.status_code == 200, r2.text
    assert r2.json()["user"]["id"] == uid
