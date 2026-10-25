"""Kakao 소셜 로그인 — access_token 검증 + 사용자 정보 조회.

앱이 Kakao SDK로 받은 access_token을 서버가 Kakao API로 검증한다:
  ① GET /v1/user/access_token_info → 토큰의 app_id가 우리 kakao_app_id와 일치(우리 앱 토큰인지)
  ② GET /v2/user/me → kakao id(sub) + kakao_account.email(동의 시) 획득

TLS: 홈서버 MITM 대응으로 llm_verify_tls를 따르는 httpx 클라이언트 사용
(email/turnstile/google/apple과 동일 패턴 — verify 토글).
"""
import logging

import httpx

from app.config import Settings

log = logging.getLogger(__name__)

_TOKEN_INFO_URL = "https://kapi.kakao.com/v1/user/access_token_info"
_USER_ME_URL = "https://kapi.kakao.com/v2/user/me"


class KakaoTokenError(Exception):
    """access_token 검증 실패 — 호출자가 401로 변환."""


def _verify_tls(settings: Settings) -> bool:
    return settings.llm_verify_tls


async def verify_kakao_access_token(settings: Settings, access_token: str) -> dict:
    """access_token을 검증하고 {"sub", "email"} dict 반환. 실패 시 KakaoTokenError.

    검증 항목: access_token_info의 app_id == kakao_app_id(우리 앱 토큰인지).
    email은 동의 항목이라 없을 수 있음(호출자가 정책 결정).
    """
    app_id = settings.kakao_app_id.strip()
    if not app_id:
        raise KakaoTokenError("kakao login not configured")
    if not access_token:
        raise KakaoTokenError("missing access_token")

    headers = {"Authorization": f"Bearer {access_token}"}
    try:
        async with httpx.AsyncClient(timeout=10, verify=_verify_tls(settings)) as c:
            info = await c.get(_TOKEN_INFO_URL, headers=headers)
            if info.status_code != 200:
                raise KakaoTokenError(f"token info rejected (status={info.status_code})")
            info_data = info.json()

            # app_id: 토큰이 우리 카카오 앱에 발급된 것인지 확인(다른 앱 토큰 거부).
            token_app_id = info_data.get("app_id")
            if str(token_app_id) != app_id:
                raise KakaoTokenError("app_id mismatch")

            me = await c.get(_USER_ME_URL, headers=headers)
            if me.status_code != 200:
                raise KakaoTokenError(f"user/me rejected (status={me.status_code})")
            me_data = me.json()
    except KakaoTokenError:
        raise
    except Exception as e:  # 네트워크/TLS 오류
        log.warning("kakao api request failed: %s", e)
        raise KakaoTokenError("token verification request failed") from e

    sub = me_data.get("id")
    if sub is None:
        raise KakaoTokenError("missing kakao id")
    account = me_data.get("kakao_account") or {}
    email = account.get("email")
    # email_verified 미동의/미인증이면 email을 신뢰하지 않음(보수적).
    if email and account.get("is_email_verified") is False:
        email = None

    return {"sub": str(sub), "email": email}
