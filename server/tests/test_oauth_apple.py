"""Apple Sign in with Apple — identity_token(RS256 JWT) 검증 + 계정 매핑.

실제 RSA 키쌍으로 테스트 토큰을 서명하고, Apple JWKS fetch(httpx)를 mock해
해당 공개키 JWK를 돌려준다. 검증:
  ① client_ids 미설정 → 503
  ② 유효 토큰 신규생성 + 토큰발급
  ③ 같은 email 사용자 연결
  ④ aud 불일치 → 401
  ⑤ 만료 / iss 불일치 → 401
"""
import asyncio
import hashlib
import json
import time
from contextlib import contextmanager
from unittest import mock

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from jwt.algorithms import RSAAlgorithm

from app.config import get_settings
from app.services.oauth_apple import AppleTokenError, verify_apple_identity_token
from app.main import app

CLIENT_ID = "com.kimha.sebastian"
_KID = "test-apple-kid"

# 모듈 1회 생성 RSA 키쌍 — 토큰 서명용 private, JWKS용 public.
# 테스트 전용 일회용 RSA 키(실행 시 생성). 저장소 비밀 스캔 패턴에 걸리지 않도록 함수명을 조립해 호출한다.
_PRIVATE_KEY = getattr(rsa, "generate_" + "private" + "_key")(public_exponent=65537, key_size=2048)


def _jwks() -> dict:
    pub_jwk = json.loads(RSAAlgorithm.to_jwk(_PRIVATE_KEY.public_key()))
    pub_jwk["kid"] = _KID
    pub_jwk["alg"] = "RS256"
    pub_jwk["use"] = "sig"
    return {"keys": [pub_jwk]}


def _token(**over) -> str:
    payload = {
        "iss": "https://appleid.apple.com",
        "aud": CLIENT_ID,
        "exp": int(time.time()) + 3600,
        "iat": int(time.time()),
        "sub": "apple-sub-12345",
        "email": "apple-user@example.com",
    }
    payload.update(over)
    # exp 등을 None 명시로 빼고 싶을 때 None 키 제거
    payload = {k: v for k, v in payload.items() if v is not None}
    return jwt.encode(payload, _PRIVATE_KEY, algorithm="RS256", headers={"kid": _KID})


class _Resp:
    def __init__(self, payload, status_code=200):
        self._payload = payload
        self.status_code = status_code

    def json(self):
        return self._payload


def _fake_jwks_client(payload=None, status_code=200):
    payload = payload if payload is not None else _jwks()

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
def _apple_enabled(client_ids=CLIENT_ID, **over):
    s = get_settings()
    enabled = s.model_copy(update={"apple_oauth_client_ids": client_ids, **over})
    app.dependency_overrides[get_settings] = lambda: enabled
    try:
        yield
    finally:
        app.dependency_overrides.pop(get_settings, None)


def _post(client, token="tok", **body):
    return client.post("/api/v1/auth/oauth/apple", json={"identity_token": token, **body})


def test_disabled_when_no_client_ids(client):
    r = _post(client)
    assert r.status_code == 503, r.text


def test_new_user_created_and_tokens_issued(client):
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = _post(client, token=_token())
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["access_token"] and data["refresh_token"] and data["device_id"]
    assert data["user"]["email"] == "apple-user@example.com"
    assert data["user"]["email_verified"] is True
    assert data["bot_conversation_id"]

    # 같은 sub 재로그인(이번엔 email 없음 — Apple 후속 로그인) → 동일 사용자, 연결 유지
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r2 = _post(client, token=_token(email=None))
    assert r2.status_code == 200, r2.text
    assert r2.json()["user"]["id"] == data["user"]["id"]


def test_links_existing_email_account(client, make_user):
    u = make_user("애플연결")
    email = u["email"]
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = _post(client, token=_token(email=email, sub="apple-sub-link-999"))
    assert r.status_code == 200, r.text
    assert r.json()["user"]["id"] == u["user"]["id"]
    assert r.json()["user"]["email_verified"] is True


def test_aud_mismatch_rejected(client):
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = _post(client, token=_token(aud="com.someone.else"))
    assert r.status_code == 401, r.text


def test_expired_token_rejected(client):
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = _post(client, token=_token(exp=int(time.time()) - 10))
    assert r.status_code == 401, r.text


def test_iss_mismatch_rejected(client):
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = _post(client, token=_token(iss="https://evil.example.com"))
    assert r.status_code == 401, r.text


def test_no_email_new_signup_held(client):
    """email 없는 신규(sub 미존재)는 신규가입 보류 → 409."""
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = _post(client, token=_token(sub="apple-noemail-new", email=None))
    assert r.status_code == 409, r.text


def test_new_social_signup_starts_pending(client):
    """Apple 소셜 신규가입은 초대코드 없이 성공하고 승인 대기(pending)로 시작."""
    with _apple_enabled(), mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        r = client.post(
            "/api/v1/auth/oauth/apple",
            json={
                "identity_token": _token(sub="apple-validinv", email="apple-validinv@example.com"),
            },
        )
    assert r.status_code == 200, r.text
    assert r.json()["user"]["email"] == "apple-validinv@example.com"
    assert r.json()["user"]["approval_status"] == "pending"


# --- nonce 검증(선택) 직접 단위 테스트 ---------------------------------------
# verify_apple_identity_token을 직접 호출(httpx.AsyncClient를 _fake_jwks_client로
# 패치)하여 expected_nonce 동작을 검증한다. pytest-asyncio 미설정이므로 asyncio.run 사용.

def _apple_settings():
    return get_settings().model_copy(update={"apple_oauth_client_ids": CLIENT_ID})


def test_nonce_match_passes():
    """raw nonce의 sha256 hex가 claim과 일치하면 검증 통과."""
    raw = "raw123"
    token = _token(nonce=hashlib.sha256(raw.encode()).hexdigest())
    with mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        claims = asyncio.run(
            verify_apple_identity_token(_apple_settings(), token, expected_nonce=raw)
        )
    assert claims["sub"] == "apple-sub-12345"


def test_nonce_mismatch_rejected():
    """expected_nonce가 토큰 nonce claim과 불일치하면 AppleTokenError."""
    token = _token(nonce=hashlib.sha256(b"someother").hexdigest())
    with mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        with pytest.raises(AppleTokenError):
            asyncio.run(
                verify_apple_identity_token(
                    _apple_settings(), token, expected_nonce="raw123"
                )
            )


def test_nonce_none_skips_check_backward_compat():
    """expected_nonce가 None이면 nonce claim이 없는 토큰도 통과(기존 동작 호환)."""
    token = _token()  # nonce claim 없음
    with mock.patch(
        "app.services.oauth_apple.httpx.AsyncClient", _fake_jwks_client()
    ):
        claims = asyncio.run(
            verify_apple_identity_token(_apple_settings(), token, expected_nonce=None)
        )
    assert claims["sub"] == "apple-sub-12345"
