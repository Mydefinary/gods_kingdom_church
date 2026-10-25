"""감사 로그 조회 API (FR-ADM-04) — 시스템 관리자·담임목사.

GET /api/v1/audit — 최근 감사 로그(최대 limit건)
"""
from fastapi import APIRouter, Query
from sqlalchemy import select

from app.api.deps import AdminDep, SessionDep
from app.modules.audit.models import AuditLog

router = APIRouter(prefix="/api/v1/audit", tags=["audit"])


@router.get("")
async def list_audit_logs(
    session: SessionDep, _admin: AdminDep, limit: int = Query(default=100, ge=1, le=500)
):
    rows = (
        await session.execute(select(AuditLog).order_by(AuditLog.id.desc()).limit(limit))
    ).scalars().all()
    return {
        "items": [
            {
                "id": r.id,
                "actor_user_id": r.actor_user_id,
                "action": r.action,
                "target_type": r.target_type,
                "target_id": r.target_id,
                "summary": r.summary,
                "ip": r.ip,
                "created_at": r.created_at.isoformat() if r.created_at else None,
            }
            for r in rows
        ]
    }
