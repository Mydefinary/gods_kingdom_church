import asyncio
import os
import tempfile

# app 모듈 import 전에 테스트 환경 고정 — 실서버 .env 값(키·URL)이 테스트로 새지 않게 전부 덮어쓴다.
_tmpdb = os.path.join(tempfile.mkdtemp(prefix="church-test-"), "test.db")
os.environ.update(
    {
        "DATABASE_URL": f"sqlite+aiosqlite:///{_tmpdb}",
        "REDIS_URL": "redis://test-not-used:1/0",
        "JWT_SECRET": "test-secret-0123456789abcdef0123456789abcdef",
        "DEV_CREATE_ALL": "true",
        # 최초 관리자 부트스트랩(이 이메일로 가입하면 자동 승인 + sysadmin) — admin_user 픽스처용
        "BOOTSTRAP_SYSADMIN_EMAILS": "admin@example.com",
        # LLM 제공자 — 실서버 값이 새지 않도록 고정(필요한 테스트는 monkeypatch)
        "LLM_DEFAULT_PROVIDER": "ollama",
        "LLM_FORCE_PROVIDER": "",
        "OLLAMA_BASE_URL": "",
        "OLLAMA_API_KEY": "",
        "OLLAMA_MODEL": "gemma-test",
        "OLLAMA_THINKING": "false",
        "OLLAMA_TIMEOUT_SECONDS": "300",
        "ANTHROPIC_API_KEY": "",
        "ANTHROPIC_BASE_URL": "",
        "WORKER_STALE_MS": "300000",
        "WORKER_LEASE_TTL": "600",
        # 이메일 발송은 테스트에서 graceful no-op
        "RESEND_API_KEY": "",
        # Turnstile 비활성(secret 비움 → 검증 스킵)
        "TURNSTILE_SECRET": "",
        # 스토리지는 테스트에서 항상 로컬
        "STORAGE_BACKEND": "local",
        "STORAGE_S3_BUCKET": "",
        "STORAGE_S3_ENDPOINT": "",
        "NAS_MIRROR_ROOT": "",
        # 소셜 로그인 기본 비활성 — 필요한 테스트만 monkeypatch로 설정
        "GOOGLE_OAUTH_CLIENT_IDS": "",
        "APPLE_OAUTH_CLIENT_IDS": "",
        "KAKAO_APP_ID": "",
        # 로그인 레이트리밋 기본 비활성(0) — 전용 테스트만 임시로 켠다
        "LOGIN_RATE_PER_EMAIL_MIN": "0",
        "LOGIN_RATE_PER_IP_MIN": "0",
        "REFRESH_RATE_PER_IP_MIN": "0",
        # 임베딩 비활성
        "EMBEDDING_BASE_URL": "",
        "EMBEDDING_FALLBACK": "",
        "EMBEDDING_API_KEY": "",
        "FCM_CREDENTIALS_FILE": "",
        # 쿠키 방식 테스트는 http://testserver → Secure 끄고 host-only
        "REFRESH_COOKIE_SECURE": "false",
        "REFRESH_COOKIE_DOMAIN": "",
    }
)

import fakeredis.aioredis  # noqa: E402
import pytest  # noqa: E402
from starlette.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402


@pytest.fixture(scope="session")
def client():
    # lifespan 전에 redis를 fakeredis로 교체 (lifespan은 기존 app.state.redis를 존중)
    app.state.redis = fakeredis.aioredis.FakeRedis(decode_responses=True)
    with TestClient(app) as c:
        yield c


def approve_user_id(user_id: str, roles: list[str] | None = None, *, full_member: bool = False) -> str:
    """테스트용: 계정을 DB에서 직접 승인(교인 생성 + 역할 부여). member_id 반환."""

    async def _go():
        from app.db import SessionLocal
        from app.models import User
        from app.modules.members.models import Member
        from app.modules.members.service import approve_user

        async with SessionLocal() as session:
            user = await session.get(User, user_id)
            member = await approve_user(session, user, approver_id=None, roles=roles or ["member"])
            if full_member:
                m = await session.get(Member, member.id)
                m.is_full_member = True
            await session.commit()
            return member.id

    return asyncio.run(_go())


def _register_and_login(client, email: str, nickname: str) -> dict:
    r = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "password123", "nickname": nickname},
    )
    assert r.status_code == 201, r.text
    bot_conv = r.json()["bot_conversation_id"]
    r = client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": "password123", "device": {"platform": "test"}},
    )
    assert r.status_code == 200, r.text
    data = r.json()
    return {
        "email": email,
        "user": data["user"],
        "access_token": data["access_token"],
        "refresh_token": data["refresh_token"],
        "bot_conversation_id": bot_conv,
        "headers": {"Authorization": f"Bearer {data['access_token']}"},
    }


@pytest.fixture()
def make_user(client):
    """가입 + 로그인. 기본은 승인된 성도(member) — 메신저 등 승인 전용 API 테스트용.

    approved=False면 승인 대기(pending) 상태로 둔다. roles로 역할 지정.
    """
    counter = {"n": 0}

    def _make(nickname: str | None = None, *, approved: bool = True,
              roles: list[str] | None = None, full_member: bool = False):
        counter["n"] += 1
        email = f"user{counter['n']}-{os.urandom(3).hex()}@example.com"
        nickname = nickname or f"유저{counter['n']}"
        u = _register_and_login(client, email, nickname)
        if approved:
            u["member_id"] = approve_user_id(u["user"]["id"], roles, full_member=full_member)
        return u

    return _make


@pytest.fixture(scope="session")
def admin_user(client):
    """BOOTSTRAP_SYSADMIN_EMAILS로 자동 승인된 시스템 관리자(세션당 1명)."""
    return _register_and_login(client, "admin@example.com", "관리자")
