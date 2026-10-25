"""행사 앨범·타임라인 API (FR-EVT-*, FR-HIS-*).

GET /api/v1/church-events          — 행사 목록(비로그인·미승인은 public만)
GET /api/v1/church-events/timeline — 게시된 10년 타임라인 항목
TODO(Phase 1): 사진 업로드(EXIF 제거·WebP·썸네일)·동의 확인·미러 큐 적재·게시 중단 요청.
"""
from fastapi import APIRouter
from sqlalchemy import select

from app.api.deps import OptionalUserDep, SessionDep
from app.modules.church_events.models import ChurchEvent, TimelineItem

router = APIRouter(prefix="/api/v1/church-events", tags=["church_events"])


@router.get("")
async def list_events(session: SessionDep, user: OptionalUserDep):
    stmt = select(ChurchEvent).order_by(ChurchEvent.event_date.desc())
    if user is None or user.approval_status != "approved":
        stmt = stmt.where(ChurchEvent.visibility == "public")
    rows = (await session.execute(stmt)).scalars().all()
    return {
        "items": [
            {
                "id": e.id,
                "title": e.title,
                "event_date": e.event_date.isoformat(),
                "location": e.location,
                "category": e.category,
                "visibility": e.visibility,
            }
            for e in rows
        ]
    }


@router.get("/timeline")
async def list_timeline(session: SessionDep):
    rows = (
        await session.execute(
            select(TimelineItem)
            .where(TimelineItem.published.is_(True))
            .order_by(TimelineItem.year, TimelineItem.sort_order)
        )
    ).scalars().all()
    return {
        "items": [
            {"id": t.id, "year": t.year, "title": t.title, "summary": t.summary,
             "event_id": t.event_id}
            for t in rows
        ]
    }
