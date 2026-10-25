"""기도 API (FR-PRY-*).

GET /api/v1/prayers — 내가 볼 수 있는 기도 제목(내 것 + 전체 공개). 승인 교인 전용.
TODO(Phase 2): 등록·수정, 조 공개 범위(내 조 확인), "기도했어요"(명단은 작성자만),
응답된 기도 전환, 조장 모아보기, 알림 스케줄 CRUD.
"""
from fastapi import APIRouter
from sqlalchemy import or_, select

from app.api.deps import ApprovedUserDep, SessionDep
from app.modules.prayers.models import PrayerRequest

router = APIRouter(prefix="/api/v1/prayers", tags=["prayers"])


@router.get("")
async def list_prayers(session: SessionDep, user: ApprovedUserDep):
    rows = (
        await session.execute(
            select(PrayerRequest)
            .where(
                or_(
                    PrayerRequest.author_user_id == user.id,
                    PrayerRequest.visibility == "all",
                )
            )
            .order_by(PrayerRequest.id.desc())
        )
    ).scalars().all()
    return {
        "items": [
            {
                "id": p.id,
                "title": p.title,
                "visibility": p.visibility,
                "status": p.status,
                "ends_on": p.ends_on.isoformat() if p.ends_on else None,
                "mine": p.author_user_id == user.id,
            }
            for p in rows
        ]
    }
