"""Apple Sign in with Apple — identity_token(RS256 JWT) 검증.

앱이 Sign in with Apple로 받은 identity_token(JWT)을 서버가 Apple 공개키(JWKS)로
직접 검증한다. Google과 달리 tokeninfo류 단일 엔드포인트가 없어 JWKS를 받아 RS256 서명을
검증한다(PyJWT[crypto]).

TLS: 홈서버 Avast/백신 MITM 대응으로 llm_verify_tls를 따르는 httpx 클라이언트로 JWKS fetch
(email/turnstile/google과 동일 패턴 — verify 토글).
"""
import hashlib
import json
import logging
import time

import httpx
import jwt
from jwt.algorithms import RSAAlgorithm

from app.config import Settings

log = logging.getLogger(__name__)

_JWKS_URL = "https://appleid.apple.com/auth/keys"
_VALID_ISS = "https://appleid.apple.com"


class AppleTokenError(Exception):
    """identity_token 검증 실패 — 호출자가 401로 변환."""


def _verify_tls(settings: Settings) -> bool:
    return settings.llm_verify_tls


async def _fetch_jwks(settings: Settings) -> list[dict]:
    try:
        async with httpx.AsyncClient(timeout=10, verify=_verify_tls(settings)) as c:
            r = await c.get(_JWKS_URL)
    except Exception as e:  # 네트워크/TLS 오류
        log.warning("apple jwks request failed: %s", e)
        raise AppleTokenError("jwks request failed") from e
    if r.status_code != 200:
        raise AppleTokenError(f"jwks fetch rejected (status={r.status_code})")
    try:
        keys = r.json().get("keys")
    except ValueError as e:
        raise AppleTokenError("invalid jwks response") from e
    if not keys:
        raise AppleTokenError("empty jwks")
    return keys


def _public_key_for(keys: list[dict], kid: str):
    for k in keys:
        if k.get("kid") == kid:
            return RSAAlgorithm.from_jwk(json.dumps(k))
    raise AppleTokenError("matching jwk not found")


async def verify_apple_identity_token(
    settings: Settings, identity_token: str, *, expected_nonce: str | None = None
) -> dict:
    """identity_token을 검증하고 claim dict 반환. 실패 시 AppleTokenError.

    검증 항목: 서명(Apple JWKS, RS256), aud ∈ 허용 client_ids, iss=appleid.apple.com,
    exp 미만료. email은 첫 로그인에만 올 수 있어 필수 아님(호출자가 정책 결정).

    expected_nonce: 클라이언트가 인증 요청 시 보낸 원본 nonce(raw). 값이 주어지면
        (비어있지 않으면) replay 방지를 위해 nonce를 검증한다. Apple은 identity_token의
        `nonce` claim에 원본 nonce의 SHA-256 hex digest를 담으므로,
        sha256(expected_nonce)와 claim이 일치해야 한다(불일치/누락 → AppleTokenError).
        None/빈 문자열이면 nonce 검증을 건너뛴다(기존 동작 유지 — nonce를 쓰지 않는 호출자 호환).
    """
    allowed = settings.apple_oauth_client_id_list()
    if not allowed:
        raise AppleTokenError("apple login not configured")
    if not identity_token:
        raise AppleTokenError("missing identity_token")

    # 토큰 헤더에서 kid를 읽어 해당 공개키 선택.
    try:
        header = jwt.get_unverified_header(identity_token)
    except jwt.PyJWTError as e:
        raise AppleTokenError("invalid token header") from e
    kid = header.get("kid")
    if not kid:
        raise AppleTokenError("missing kid")

    keys = await _fetch_jwks(settings)
    public_key = _public_key_for(keys, kid)

    # PyJWT가 서명·exp·iss·aud를 검증(만료/iss/aud 불일치 시 예외).
    try:
        claims = jwt.decode(
            identity_token,
            public_key,
            algorithms=["RS256"],
            audience=allowed,
            issuer=_VALID_ISS,
            options={"require": ["exp", "iss", "aud", "sub"]},
        )
    except jwt.ExpiredSignatureError as e:
        raise AppleTokenError("token expired") from e
    except jwt.InvalidAudienceError as e:
        raise AppleTokenError("aud mismatch") from e
    except jwt.InvalidIssuerError as e:
        raise AppleTokenError("iss mismatch") from e
    except jwt.PyJWTError as e:
        raise AppleTokenError(f"token verification failed: {e}") from e

    # 방어적 재확인(라이브러리 검증과 중복이나 명시적).
    exp = claims.get("exp")
    if exp is None or int(exp) <= int(time.time()):
        raise AppleTokenError("token expired")
    if claims.get("iss") != _VALID_ISS:
        raise AppleTokenError("iss mismatch")
    if not claims.get("sub"):
        raise AppleTokenError("missing sub")

    # nonce 검증(선택) — replay 방지. Apple은 raw nonce의 sha256 hex를 claim에 담는다.
    if expected_nonce:
        expected_hash = hashlib.sha256(expected_nonce.encode()).hexdigest()
        if claims.get("nonce") != expected_hash:
            raise AppleTokenError("nonce mismatch")

    return claims
