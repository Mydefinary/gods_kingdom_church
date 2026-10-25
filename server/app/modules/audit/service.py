"""감사 로그 기록 헬퍼. 호출자 트랜잭션에 함께 커밋된다(별도 commit 없음)."""
from fastapi import Request
from sqlalchemy.ext.asyncio import AsyncSession

from app.modules.audit.models import AuditLog


def client_ip(request: Request) -> str:
    """Cloudflare 터널 뒤 실제 클라이언트 IP. CF-Connecting-IP 우선."""
    cf = request.headers.get("CF-Connecting-IP")
    if cf and cf.strip():
        return cf.strip()
    return request.client.host if request.client else "unknown"


def record_audit(
    session: AsyncSession,
    *,
    actor_id: str | None,
    action: str,
    target_type: str,
    target_id: str | None,
    summary: str | None = None,
    ip: str | None = None,
) -> AuditLog:
    log = AuditLog(
        actor_user_id=actor_id,
        action=action,
        target_type=target_type,
        target_id=target_id,
        summary=(summary or "")[:500] or None,
        ip=ip,
    )
    session.add(log)
    return log
