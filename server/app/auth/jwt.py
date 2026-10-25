import datetime as dt
import hashlib
import secrets

import jwt as pyjwt

from app.config import Settings


class TokenError(Exception):
    pass


def create_access_token(user_id: str, settings: Settings) -> str:
    now = dt.datetime.now(dt.timezone.utc)
    payload = {
        "sub": user_id,
        "type": "access",
        "iat": now,
        "exp": now + dt.timedelta(minutes=settings.access_token_minutes),
    }
    return pyjwt.encode(payload, settings.jwt_secret, algorithm="HS256")


def decode_access_token(token: str, settings: Settings) -> str:
    try:
        payload = pyjwt.decode(token, settings.jwt_secret, algorithms=["HS256"])
    except pyjwt.PyJWTError as e:
        raise TokenError(str(e)) from e
    if payload.get("type") != "access" or "sub" not in payload:
        raise TokenError("invalid token type")
    return payload["sub"]


def new_refresh_token() -> str:
    return secrets.token_urlsafe(48)


def hash_refresh_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


# ====== 일회용 URL 토큰 (이메일 인증 등) ======


def generate_url_token(nbytes: int = 32) -> tuple[str, str]:
    """원문 토큰과 SHA-256 해시 쌍을 반환.

    원문은 사용자에게 메일로 전송, 해시는 DB에 저장.
    """
    raw = secrets.token_urlsafe(nbytes)
    return raw, hash_url_token(raw)


def hash_url_token(raw: str) -> str:
    """검증 시 사용. 원문 → SHA-256 hex."""
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()
