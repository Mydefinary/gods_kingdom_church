"""Cloudflare Turnstile 토큰 검증 — 봇 방지(가입·비밀번호 재설정).

`turnstile_secret` 미설정 시 검증을 스킵(True)해 점진 도입을 허용한다.
앱 위젯이 붙고 server `.env`에 secret을 넣으면 자동 활성화된다.
"""
import httpx

from app.config import Settings

_VERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"


async def verify_turnstile(
    settings: Settings, token: str | None, remoteip: str | None = None
) -> bool:
    """토큰이 유효하면 True. secret 미설정이면 검증 스킵(True). 실패/오류는 False."""
    if not settings.turnstile_secret:
        return True  # 점진 도입: secret 없으면 통과
    if not token:
        return False
    data = {"secret": settings.turnstile_secret, "response": token}
    if remoteip:
        data["remoteip"] = remoteip
    try:
        async with httpx.AsyncClient(timeout=10, verify=False) as c:
            r = await c.post(_VERIFY_URL, data=data)
        return bool(r.json().get("success"))
    except Exception:
        return False
