"""Turnstile 검증 — secret 게이팅(미설정 스킵, 설정 시 토큰 필수) + siteverify 결과."""
import asyncio
from unittest import mock

from app.config import Settings
from app.services.turnstile import verify_turnstile


class _Resp:
    def __init__(self, payload):
        self._payload = payload

    def json(self):
        return self._payload


def _fake_client(payload):
    class _Client:
        def __init__(self, *a, **k):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def post(self, *a, **k):
            return _Resp(payload)

    return _Client


def test_skip_when_secret_unset():
    s = Settings(turnstile_secret="")
    assert asyncio.run(verify_turnstile(s, None)) is True


def test_fail_when_secret_set_but_no_token():
    s = Settings(turnstile_secret="sk_test")
    assert asyncio.run(verify_turnstile(s, None)) is False


def test_success_on_siteverify_ok():
    s = Settings(turnstile_secret="sk_test")
    with mock.patch("app.services.turnstile.httpx.AsyncClient", _fake_client({"success": True})):
        assert asyncio.run(verify_turnstile(s, "tok")) is True


def test_fail_on_siteverify_reject():
    s = Settings(turnstile_secret="sk_test")
    payload = {"success": False, "error-codes": ["invalid-input-response"]}
    with mock.patch("app.services.turnstile.httpx.AsyncClient", _fake_client(payload)):
        assert asyncio.run(verify_turnstile(s, "tok")) is False
