"""Google ID 토큰 검증(BL-07) — tokeninfo 엔드포인트 사용.

앱이 google_sign_in으로 받은 ID 토큰을 서버가 검증한다. 공개키 직접 검증 대신
Google의 tokeninfo 엔드포인트를 호출해 claim을 받는다(의존성 최소·구현 단순).

TLS: 홈서버 Avast/백신이 TLS를 MITM 검사하는 환경 대응으로 llm_verify_tls를 따르는
httpx 클라이언트를 쓴다(email/turnstile/llm과 동일 패턴 — verify 토글).
"""
import logging

import httpx

from app.config import Settings

log = logging.getLogger(__name__)

_TOKENINFO_URL = "https://oauth2.googleapis.com/tokeninfo"
_VALID_ISS = ("accounts.google.com", "https://accounts.google.com")


class GoogleTokenError(Exception):
    """ID 토큰 검증 실패 — 호출자가 401로 변환."""


def _verify_tls(settings: Settings) -> bool:
    # llm_verify_tls=True(기본)면 인증서 검증. 홈서버 MITM 환경에선 .env에서 false.
    return settings.llm_verify_tls


async def verify_google_id_token(settings: Settings, id_token: str) -> dict:
    """ID 토큰을 검증하고 claim dict를 반환. 실패 시 GoogleTokenError.

    검증 항목: aud ∈ 허용 client_ids, iss ∈ 구글, exp 미만료, email_verified=true.
    (tokeninfo는 서명·exp를 서버측에서 이미 검증하나, 방어적으로 재확인한다.)
    """
    allowed = settings.google_oauth_client_id_list()
    if not allowed:
        raise GoogleTokenError("google login not configured")
    if not id_token:
        raise GoogleTokenError("missing id_token")

    try:
        async with httpx.AsyncClient(timeout=10, verify=_verify_tls(settings)) as c:
            r = await c.get(_TOKENINFO_URL, params={"id_token": id_token})
    except Exception as e:  # 네트워크/TLS 오류
        log.warning("google tokeninfo request failed: %s", e)
        raise GoogleTokenError("token verification request failed") from e

    if r.status_code != 200:
        raise GoogleTokenError(f"tokeninfo rejected token (status={r.status_code})")

    try:
        claims = r.json()
    except ValueError as e:
        raise GoogleTokenError("invalid tokeninfo response") from e

    # aud(audience): 우리 client id 중 하나여야 함.
    if claims.get("aud") not in allowed:
        raise GoogleTokenError("aud mismatch")
    # iss(issuer): 구글이어야 함.
    if claims.get("iss") not in _VALID_ISS:
        raise GoogleTokenError("iss mismatch")
    # exp: 미만료(tokeninfo는 만료 토큰을 보통 400으로 거절하나 방어적으로 재확인).
    exp = claims.get("exp")
    try:
        import time

        if exp is None or int(exp) <= int(time.time()):
            raise GoogleTokenError("token expired")
    except (TypeError, ValueError) as e:
        raise GoogleTokenError("invalid exp") from e
    # email_verified: 구글이 이메일 소유를 확인했어야 함(문자열 "true" 또는 bool).
    ev = claims.get("email_verified")
    if not (ev is True or ev == "true"):
        raise GoogleTokenError("email not verified")
    if not claims.get("email"):
        raise GoogleTokenError("missing email")
    sub = claims.get("sub")
    if not sub:
        raise GoogleTokenError("missing sub")

    return claims
