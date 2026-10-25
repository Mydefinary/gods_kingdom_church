"""NAS 미러링 상태 API (FR-ADM-07) — 시스템 관리자 전용.

GET /api/v1/mirror        — 최근 미러 작업 목록
GET /api/v1/mirror/status — 상태별 건수(미러링 대기 건수)
"""
from fastapi import APIRouter, Depends
from sqlalchemy import func, select

from app.api.deps import SessionDep, require_roles
from app.modules.mirror.models import MirrorJob

router = APIRouter(
    prefix="/api/v1/mirror", tags=["mirror"], dependencies=[Depends(require_roles("sysadmin"))]
)


@router.get("")
async def list_mirror_jobs(session: SessionDep):
    rows = (
        await session.execute(select(MirrorJob).order_by(MirrorJob.id.desc()).limit(100))
    ).scalars().all()
    return {
        "items": [
            {"id": j.id, "media_asset_id": j.media_asset_id, "status": j.status,
             "attempts": j.attempts, "dest_path": j.dest_path}
            for j in rows
        ]
    }


@router.get("/status")
async def mirror_status(session: SessionDep):
    rows = (
        await session.execute(select(MirrorJob.status, func.count()).group_by(MirrorJob.status))
    ).all()
    counts = {status: n for status, n in rows}
    return {"counts": counts, "pending": counts.get("queued", 0) + counts.get("running", 0)}
