"""이메일 발송 — Resend REST API 직접 호출.

Resend Python SDK는 requests 기반이라 SSL verify=False 우회가 어렵다.
한국 환경 AV의 TLS 검사로 인증서 검증이 깨지므로 httpx로 직접 호출한다.
(세바스찬 패턴 이식 — 운영 안정화 후 system CA 주입 방식으로 전환 TODO.)

키(resend_api_key) 미설정 시 발송은 graceful no-op(False 반환) — 개발·테스트 환경.
"""

import logging

import httpx

from app.config import Settings, get_settings

log = logging.getLogger(__name__)

_RESEND_API = "https://api.resend.com/emails"


def _from_field(settings: Settings) -> str:
    return f"{settings.email_from_name} <{settings.email_from}>"


def _send(to_email: str, subject: str, html: str, text: str, settings: Settings | None = None) -> bool:
    settings = settings or get_settings()
    if not settings.resend_api_key:
        log.warning("RESEND_API_KEY 미설정 — 이메일 발송 스킵 (개발용)")
        return False
    payload = {
        "from": _from_field(settings),
        "to": [to_email],
        "subject": subject,
        "html": html,
        "text": text,
    }
    headers = {
        "Authorization": f"Bearer {settings.resend_api_key}",
        "Content-Type": "application/json",
    }
    try:
        # 한국 AV TLS 검사 우회 — verify=False (세바스찬 패턴)
        with httpx.Client(timeout=10, verify=False) as c:
            r = c.post(_RESEND_API, json=payload, headers=headers)
        if r.status_code in (200, 201, 202):
            body = (
                r.json()
                if r.headers.get("content-type", "").startswith("application/json")
                else {}
            )
            log.info("이메일 발송 OK to=%s id=%s", to_email[:4] + "***", body.get("id"))
            return True
        log.error("Resend 응답 비정상 %s: %s", r.status_code, r.text[:300])
        return False
    except Exception as exc:  # noqa: BLE001
        log.exception("Resend 호출 실패: %s", exc)
        return False


def send_verification_email(
    to_email: str, nickname: str, verify_url: str, settings: Settings | None = None
) -> bool:
    settings = settings or get_settings()
    html = _verification_html(nickname, verify_url, settings)
    text = (
        f"{nickname}님, {settings.site_name_ko}에 가입해주셔서 감사합니다.\n\n"
        f"아래 링크를 24시간 안에 클릭해 이메일을 인증해주세요.\n{verify_url}\n\n"
        f"본인이 가입하지 않았다면 이 메일을 무시해주세요."
    )
    return _send(
        to_email,
        f"[{settings.site_name_ko}] 이메일 인증을 완료해주세요",
        html,
        text,
        settings,
    )


def send_password_reset_email(
    to_email: str, nickname: str, reset_url: str, settings: Settings | None = None
) -> bool:
    settings = settings or get_settings()
    html = _password_reset_html(nickname, reset_url, settings)
    text = (
        f"{nickname}님, {settings.site_name_ko} 비밀번호 재설정 요청을 받았습니다.\n\n"
        f"아래 링크를 2시간 안에 클릭해 새 비밀번호를 설정해주세요.\n{reset_url}\n\n"
        f"본인이 요청하지 않았다면 이 메일을 무시해주세요. 계정은 안전합니다."
    )
    return _send(
        to_email,
        f"[{settings.site_name_ko}] 비밀번호 재설정 안내",
        html,
        text,
        settings,
    )


# ---- HTML 템플릿 ----


def _verification_html(nickname: str, verify_url: str, settings: Settings) -> str:
    return f"""\
<!DOCTYPE html>
<html lang="ko">
<body style="font-family: -apple-system, 'Apple SD Gothic Neo', system-ui, sans-serif; line-height: 1.6; color: #1f2937; max-width: 560px; margin: 0 auto; padding: 24px;">
  <h2 style="margin: 0 0 16px;">{settings.site_name_ko}</h2>
  <p>{nickname}님 안녕하세요.</p>
  <p>가입을 환영합니다. 아래 버튼을 눌러 이메일을 인증해주세요.</p>
  <p style="margin: 28px 0;">
    <a href="{verify_url}" style="display: inline-block; padding: 12px 24px; background: #1f2937; color: #fff; text-decoration: none; border-radius: 6px; font-weight: 600;">이메일 인증하기</a>
  </p>
  <p style="font-size: 13px; color: #6b7280;">버튼이 동작하지 않으면 아래 링크를 복사해 주소창에 붙여넣으세요.<br>
    <a href="{verify_url}" style="word-break: break-all; color: #3b82f6;">{verify_url}</a>
  </p>
  <hr style="margin: 32px 0; border: 0; border-top: 1px solid #e5e7eb;">
  <p style="font-size: 12px; color: #9ca3af;">
    이 링크는 24시간 동안 유효합니다. 본인이 가입하지 않았다면 이 메일을 무시해주세요.<br>
    {settings.site_url}
  </p>
</body>
</html>"""


def _password_reset_html(nickname: str, reset_url: str, settings: Settings) -> str:
    return f"""\
<!DOCTYPE html>
<html lang="ko">
<body style="font-family: -apple-system, 'Apple SD Gothic Neo', system-ui, sans-serif; line-height: 1.6; color: #1f2937; max-width: 560px; margin: 0 auto; padding: 24px;">
  <h2 style="margin: 0 0 16px;">{settings.site_name_ko}</h2>
  <p>{nickname}님,</p>
  <p>비밀번호 재설정 요청을 받았습니다. 아래 버튼을 눌러 새 비밀번호를 설정해주세요.</p>
  <p style="margin: 28px 0;">
    <a href="{reset_url}" style="display: inline-block; padding: 12px 24px; background: #1f2937; color: #fff; text-decoration: none; border-radius: 6px; font-weight: 600;">비밀번호 재설정</a>
  </p>
  <p style="font-size: 13px; color: #6b7280;">버튼이 동작하지 않으면 아래 링크를 복사해 주소창에 붙여넣으세요.<br>
    <a href="{reset_url}" style="word-break: break-all; color: #3b82f6;">{reset_url}</a>
  </p>
  <hr style="margin: 32px 0; border: 0; border-top: 1px solid #e5e7eb;">
  <p style="font-size: 12px; color: #9ca3af;">
    이 링크는 2시간 동안만 유효합니다. 본인이 요청하지 않았다면 이 메일을 무시해주세요 — 계정은 안전합니다.<br>
    {settings.site_url}
  </p>
</body>
</html>"""
