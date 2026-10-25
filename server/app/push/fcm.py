"""FCM 푸시 — WS 비접속 사용자에게 새 메시지 알림.

firebase-admin은 동기 SDK라 to_thread로 감싼다. FCM_CREDENTIALS_FILE 미설정 시 no-op
(MVP 로컬 개발은 푸시 없이 동작, M4 운영 시 서비스 계정 JSON 경로만 .env에 추가).
"""
import asyncio
import logging

from app.config import Settings

logger = logging.getLogger(__name__)

_app = None
_init_failed = False


def _ensure_app(settings: Settings):
    global _app, _init_failed
    if _app is not None or _init_failed:
        return _app
    if not settings.fcm_credentials_file:
        _init_failed = True
        return None
    try:
        import firebase_admin
        from firebase_admin import credentials

        cred = credentials.Certificate(settings.fcm_credentials_file)
        _app = firebase_admin.initialize_app(cred)
        logger.info("FCM initialized")
    except Exception:
        logger.exception("FCM 초기화 실패 — 푸시 비활성화")
        _init_failed = True
    return _app


def fcm_configured(settings: Settings) -> bool:
    return bool(settings.fcm_credentials_file) and not _init_failed


def _send_sync(settings: Settings, tokens: list[str], title: str, body: str, data: dict) -> int:
    if _ensure_app(settings) is None:
        return 0
    from firebase_admin import messaging

    message = messaging.MulticastMessage(
        tokens=tokens,
        notification=messaging.Notification(title=title, body=body[:200]),
        data={k: str(v) for k, v in data.items()},
        android=messaging.AndroidConfig(priority="high"),
        apns=messaging.APNSConfig(
            payload=messaging.APNSPayload(aps=messaging.Aps(sound="default"))
        ),
    )
    resp = messaging.send_each_for_multicast(message)
    return resp.success_count


async def send_push(
    settings: Settings, tokens: list[str], *, title: str, body: str, data: dict | None = None
) -> None:
    """푸시 발송 (fire-and-forget 용도 — 실패는 로그만)."""
    tokens = [t for t in tokens if t]
    if not tokens or not fcm_configured(settings):
        return
    try:
        sent = await asyncio.to_thread(_send_sync, settings, tokens, title, body, data or {})
        logger.info("FCM sent %d/%d", sent, len(tokens))
    except Exception:
        logger.exception("FCM 발송 실패")
