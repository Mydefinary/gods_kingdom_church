"""Kakao 소셜 로그인 — access_token 검증 + 계정 매핑.

Kakao API httpx 호출(access_token_info, user/me)을 mock해 검증:
  ① app_id 미설정 → 503
  ② 유효 토큰 신규생성 + 토큰발급
  ③ 같은 email 사용자 연결
  ④ app_id 불일치 → 401
  ⑤ token_info non-200(만료/무효) → 401
"""
from contextlib import contextmanager
from unittest import mock

import pytest

from app.config import get_settings
from app.main import app

APP_ID = "123456"


class _Resp:
    def __init__(self, payload, status_code=200):
        self._payload = payload
        self.status_code = status_code

    def json(self):
        return self._payload


def _fake_client(*, app_id=APP_ID, kakao_id=987654321, email="kakao-user@example.com",
                 info_status=200, me_status=200, email_verified=True):
    """URL에 따라 access_token_info / user/me 응답을 분기하는 fake httpx 클라이언트."""
    account = {}
    if email is not None:
        account["email"] = email
        account["is_email_verified"] = email_verified

    class _Client:
        def __init__(self, *a, **k):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, url, *a, **k):
            if "access_token_info" in url:
                return _Resp({"id": kakao_id, "app_id": int(app_id) if app_id else None},
                             info_status)
            # user/me
            return _Resp({"id": kakao_id, "kakao_account": account}, me_status)

    return _Client


@contextmanager
def _kakao_enabled(app_id=APP_ID, **over):
    s = get_settings()
    enabled = s.model_copy(update={"kakao_app_id": app_id, **over})
    app.dependency_overrides[get_settings] = lambda: enabled
    try:
        yield
    finally:
        app.dependency_overrides.pop(get_settings, None)


def _post(client, **body):
    return client.post("/api/v1/auth/oauth/kakao", json={"access_token": "tok", **body})


def test_disabled_when_no_app_id(client):
    r = _post(client)
    assert r.status_code == 503, r.text


def test_new_user_created_and_tokens_issued(client):
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient", _fake_client()
    ):
        r = _post(client)
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["access_token"] and data["refresh_token"] and data["device_id"]
    assert data["user"]["email"] == "kakao-user@example.com"
    assert data["user"]["email_verified"] is True
    assert data["bot_conversation_id"]

    # 같은 kakao id 재로그인 → 동일 사용자(중복 생성 없음)
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient", _fake_client()
    ):
        r2 = _post(client)
    assert r2.status_code == 200, r2.text
    assert r2.json()["user"]["id"] == data["user"]["id"]


def test_links_existing_email_account(client, make_user):
    u = make_user("카카오연결")
    email = u["email"]
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient",
        _fake_client(kakao_id=555000111, email=email),
    ):
        r = _post(client)
    assert r.status_code == 200, r.text
    assert r.json()["user"]["id"] == u["user"]["id"]
    assert r.json()["user"]["email_verified"] is True


def test_app_id_mismatch_rejected(client):
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient", _fake_client(app_id="999999"),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_invalid_token_info_rejected(client):
    """access_token_info가 non-200(만료/무효 토큰) → 401."""
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient", _fake_client(info_status=401),
    ):
        r = _post(client)
    assert r.status_code == 401, r.text


def test_no_email_new_signup_held(client):
    """email 미동의 신규(id 미존재)는 신규가입 보류 → 409."""
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient",
        _fake_client(kakao_id=444000222, email=None),
    ):
        r = _post(client)
    assert r.status_code == 409, r.text


def test_new_social_signup_starts_pending(client):
    """Kakao 소셜 신규가입은 초대코드 없이 성공하고 승인 대기(pending)로 시작."""
    with _kakao_enabled(), mock.patch(
        "app.services.oauth_kakao.httpx.AsyncClient",
        _fake_client(kakao_id=222000555, email="kakao-validinv@example.com"),
    ):
        r = client.post(
            "/api/v1/auth/oauth/kakao",
            json={"access_token": "tok"},
        )
    assert r.status_code == 200, r.text
    assert r.json()["user"]["email"] == "kakao-validinv@example.com"
    assert r.json()["user"]["approval_status"] == "pending"
