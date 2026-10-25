"""주보 API (FR-BUL-*).

GET /api/v1/bulletins — 주보 목록(연도 필터). 비로그인·미승인은 공개 주보만, 승인 교인은 전체.
TODO(Phase 1): PDF 업로드(관리자)·텍스트 추출·tsvector 검색·NAS 미러 큐 적재·게시 푸시.
"""
from fastapi import APIRouter, Query
from sqlalchemy import select

from app.api.deps import OptionalUserDep, SessionDep
from app.modules.bulletins.models import Bulletin

router = APIRouter(prefix="/api/v1/bulletins", tags=["bulletins"])


@router.get("")
async def list_bulletins(
    session: SessionDep,
    user: OptionalUserDep,
    year: int | None = Query(default=None, ge=2000, le=2100),
):
    stmt = select(Bulletin).order_by(Bulletin.service_date.desc())
    if year is not None:
        stmt = stmt.where(Bulletin.year == year)
    if user is None or user.approval_status != "approved":
        stmt = stmt.where(Bulletin.visibility == "public")
    rows = (await session.execute(stmt)).scalars().all()
    return {
        "items": [
            {
                "id": b.id,
                "service_date": b.service_date.isoformat(),
                "year": b.year,
                "week": b.week,
                "title": b.title,
                "visibility": b.visibility,
            }
            for b in rows
        ]
    }
