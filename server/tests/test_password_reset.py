"""비밀번호 재설정 — forgot(enumeration 동일응답)·reset(토큰 유효/만료/재사용 거부·비번 갱신·정책) 테스트.

Resend 실제 발송은 키 미설정 시 graceful no-op이므로 mock 불필요.
"""
import asyncio
import datetime as dt

from sqlalchemy import select

from app.auth.jwt import generate_url_token, hash_url_token
from app.db import SessionLocal
from app.models import Device, PasswordReset, User, utcnow


# ---------- 헬퍼 ----------

def _store_reset_token(email: str, *, expires_hours: int = 2, used: bool = False) -> str:
    """알려진 원문 재설정 토큰을 발급해 DB에 저장하고 원문을 반환."""
    raw, hashed = generate_url_token()

    async def _store():
        async with SessionLocal() as s:
            user = (await s.execute(select(User).where(User.email == email))).scalars().first()
            s.add(
                PasswordReset(
                    user_id=user.id,
                    token_hash=hashed,
                    expires_at=utcnow() + dt.timedelta(hours=expires_hours),
                    used_at=utcnow() if used else None,
                )
            )
            await s.commit()

    asyncio.run(_store())
    return raw


def _count_active_tokens(email: str) -> int:
    async def _q():
        async with SessionLocal() as s:
            user = (await s.execute(select(User).where(User.email == email))).scalars().first()
            rows = (
                await s.execute(
                    select(PasswordReset).where(
                        PasswordReset.user_id == user.id,
                        PasswordReset.used_at.is_(None),
                    )
                )
            ).scalars().all()
            return len(rows)

    return asyncio.run(_q())


# ---------- forgot-password: enumeration 방지 ----------

def test_forgot_password_existing_email_generic(client, make_user):
    u = make_user("재설정요청유저")
    r = client.post("/api/v1/auth/forgot-password", json={"email": u["email"]})
    assert r.status_code == 200
    assert "message" in r.json()
    # 존재하는 이메일이면 토큰이 실제 발급된다.
    assert _count_active_tokens(u["email"]) == 1


def test_forgot_password_unknown_email_same_response(client, make_user):
    u = make_user("정상유저")
    known = client.post("/api/v1/auth/forgot-password", json={"email": u["email"]})
    unknown = client.post(
        "/api/v1/auth/forgot-password", json={"email": "nobody-x@example.com"}
    )
    # 존재/미존재 모두 동일 상태코드 + 동일 메시지(enumeration 방지)
    assert known.status_code == unknown.status_code == 200
    assert known.json() == unknown.json()


def test_forgot_password_reissue_clears_old_token(client, make_user):
    """재요청 시 기존 미사용 토큰은 정리되어 살아있는 토큰은 항상 1개."""
    u = make_user("재발급유저")
    client.post("/api/v1/auth/forgot-password", json={"email": u["email"]})
    client.post("/api/v1/auth/forgot-password", json={"email": u["email"]})
    assert _count_active_tokens(u["email"]) == 1


# ---------- reset-password: 토큰 검증 + 비번 갱신 ----------

def test_reset_password_success_changes_password(client, make_user):
    u = make_user("비번변경유저")
    raw = _store_reset_token(u["email"])

    r = client.post(
        "/api/v1/auth/reset-password",
        json={"token": raw, "new_password": "newpassword456"},
    )
    assert r.status_code == 200, r.text

    # 새 비번으로 로그인 성공
    ok = client.post(
        "/api/v1/auth/login",
        json={"email": u["email"], "password": "newpassword456",
              "device": {"platform": "test"}},
    )
    assert ok.status_code == 200
    # 옛 비번으로는 실패
    bad = client.post(
        "/api/v1/auth/login",
        json={"email": u["email"], "password": "password123",
              "device": {"platform": "test"}},
    )
    assert bad.status_code == 401


def test_reset_password_reused_token_rejected(client, make_user):
    u = make_user("토큰재사용유저")
    raw = _store_reset_token(u["email"])

    r1 = client.post(
        "/api/v1/auth/reset-password",
        json={"token": raw, "new_password": "firstchange1"},
    )
    assert r1.status_code == 200
    # 같은 토큰 재사용 거부
    r2 = client.post(
        "/api/v1/auth/reset-password",
        json={"token": raw, "new_password": "secondchange2"},
    )
    assert r2.status_code == 400


def test_reset_password_expired_token_rejected(client, make_user):
    u = make_user("만료재설정유저")
    raw = _store_reset_token(u["email"], expires_hours=-1)  # 이미 만료
    r = client.post(
        "/api/v1/auth/reset-password",
        json={"token": raw, "new_password": "willnotwork1"},
    )
    assert r.status_code == 400


def test_reset_password_invalid_token_rejected(client):
    r = client.post(
        "/api/v1/auth/reset-password",
        json={"token": "no-such-token", "new_password": "whatever12345"},
    )
    assert r.status_code == 400


def test_reset_password_short_password_rejected(client, make_user):
    """비번 정책: 8자 미만이면 422(pydantic min_length)."""
    u = make_user("짧은비번유저")
    raw = _store_reset_token(u["email"])
    r = client.post(
        "/api/v1/auth/reset-password",
        json={"token": raw, "new_password": "short"},
    )
    assert r.status_code == 422


def test_reset_password_invalidates_sessions(client, make_user):
    """재설정 성공 시 기존 기기(리프레시 토큰) 전부 무효화."""
    u = make_user("세션무효화유저")
    raw = _store_reset_token(u["email"])
    old_refresh = u["refresh_token"]

    client.post(
        "/api/v1/auth/reset-password",
        json={"token": raw, "new_password": "rotatedpass99"},
    )
    # 기존 리프레시 토큰으로 재발급 시도 → 무효
    r = client.post("/api/v1/auth/refresh", json={"refresh_token": old_refresh})
    assert r.status_code == 401


# ---------- 웹 폴백 GET 페이지 ----------

def test_reset_password_page_valid_token(client, make_user):
    u = make_user("웹폴백유저")
    raw = _store_reset_token(u["email"])
    r = client.get("/api/v1/auth/reset-password", params={"token": raw})
    assert r.status_code == 200
    assert "비밀번호" in r.text


def test_reset_password_page_invalid_token(client):
    r = client.get("/api/v1/auth/reset-password", params={"token": "bogus"})
    assert r.status_code == 400
