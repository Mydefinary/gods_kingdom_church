"""이메일 인증 — 토큰 생성·검증·만료·재사용 거부·재발송 테스트.

Resend 실제 발송은 키 미설정 시 graceful no-op(False)이므로 mock 불필요.
"""
import datetime as dt

from app.auth.jwt import generate_url_token, hash_url_token


# ---------- 토큰 유틸 ----------

def test_url_token_hash_roundtrip():
    raw, hashed = generate_url_token()
    assert raw and hashed
    assert raw != hashed  # 원문은 해시와 다르다
    assert len(hashed) == 64  # SHA-256 hex
    assert hash_url_token(raw) == hashed


# ---------- 가입 → /me에 email_verified 포함 ----------

def test_register_sets_unverified(client, make_user):
    u = make_user("미인증유저")
    r = client.get("/api/v1/me", headers=u["headers"])
    assert r.status_code == 200
    assert r.json()["email_verified"] is False


# ---------- 가입 시 토큰 생성 → 검증 성공 ----------

def _latest_token_hash_for(email: str) -> str:
    """가입 직후 발급된 인증 토큰의 해시를 DB에서 직접 조회 (원문은 메일로만 나감)."""
    import asyncio

    from sqlalchemy import select

    from app.db import SessionLocal
    from app.models import EmailVerification, User

    async def _q():
        async with SessionLocal() as s:
            user = (await s.execute(select(User).where(User.email == email))).scalars().first()
            ver = (
                await s.execute(
                    select(EmailVerification)
                    .where(EmailVerification.user_id == user.id)
                    .order_by(EmailVerification.created_at.desc())
                )
            ).scalars().first()
            return ver.token_hash

    return asyncio.run(_q())


def _make_raw_token_and_store(email: str) -> str:
    """알려진 원문 토큰을 발급해 DB에 저장하고 원문을 반환 (검증 테스트용)."""
    import asyncio

    from sqlalchemy import select

    from app.db import SessionLocal
    from app.models import EmailVerification, User, utcnow

    raw, hashed = generate_url_token()

    async def _store(expires_delta_hours: int = 24, used: bool = False):
        async with SessionLocal() as s:
            user = (await s.execute(select(User).where(User.email == email))).scalars().first()
            ver = EmailVerification(
                user_id=user.id,
                token_hash=hashed,
                expires_at=utcnow() + dt.timedelta(hours=expires_delta_hours),
                used_at=utcnow() if used else None,
            )
            s.add(ver)
            await s.commit()

    asyncio.run(_store())
    return raw


def test_verify_success_marks_verified(client, make_user):
    u = make_user("인증성공유저")
    raw = _make_raw_token_and_store(u["email"])

    r = client.get("/api/v1/auth/verify", params={"token": raw})
    assert r.status_code == 200
    assert "인증" in r.text

    r = client.get("/api/v1/me", headers=u["headers"])
    assert r.json()["email_verified"] is True


def test_verify_invalid_token(client):
    r = client.get("/api/v1/auth/verify", params={"token": "this-token-does-not-exist"})
    assert r.status_code == 400


def test_verify_reused_token_rejected(client, make_user):
    u = make_user("재사용거부유저")
    raw = _make_raw_token_and_store(u["email"])

    r1 = client.get("/api/v1/auth/verify", params={"token": raw})
    assert r1.status_code == 200

    # 같은 토큰 재사용 → used_at 이 있으므로 거부(이미 인증됨, 200) 또는 재검증 불가
    r2 = client.get("/api/v1/auth/verify", params={"token": raw})
    assert r2.status_code == 200
    assert "이미" in r2.text


def test_verify_expired_token_rejected(client, make_user):
    import asyncio

    from sqlalchemy import select

    from app.db import SessionLocal
    from app.models import EmailVerification, User, utcnow

    u = make_user("만료토큰유저")
    raw, hashed = generate_url_token()

    async def _store_expired():
        async with SessionLocal() as s:
            user = (await s.execute(select(User).where(User.email == u["email"]))).scalars().first()
            ver = EmailVerification(
                user_id=user.id,
                token_hash=hashed,
                expires_at=utcnow() - dt.timedelta(hours=1),  # 이미 만료
            )
            s.add(ver)
            await s.commit()

    asyncio.run(_store_expired())

    r = client.get("/api/v1/auth/verify", params={"token": raw})
    assert r.status_code == 400
    assert "만료" in r.text


# ---------- 재발송 ----------

def test_resend_verification_unauthenticated(client, make_user):
    u = make_user("재발송유저")
    r = client.post("/api/v1/auth/resend-verification", json={"email": u["email"]})
    assert r.status_code == 200
    assert "message" in r.json()


def test_resend_unknown_email_generic(client):
    """존재하지 않는 이메일도 enumeration 방지로 동일 메시지."""
    r = client.post(
        "/api/v1/auth/resend-verification", json={"email": "nobody-here@example.com"}
    )
    assert r.status_code == 200
    assert "message" in r.json()


def test_resend_my_verification_authenticated(client, make_user):
    u = make_user("본인재발송유저")
    r = client.post("/api/v1/me/resend-verification", headers=u["headers"])
    assert r.status_code == 200
    assert "message" in r.json()


def test_resend_my_verification_already_verified(client, make_user):
    u = make_user("이미인증재발송")
    raw = _make_raw_token_and_store(u["email"])
    client.get("/api/v1/auth/verify", params={"token": raw})

    r = client.post("/api/v1/me/resend-verification", headers=u["headers"])
    assert r.status_code == 200
    assert r.json().get("already_verified") is True
