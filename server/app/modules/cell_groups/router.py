"""조 모임 API (FR-GRP-*).

GET /api/v1/cell-groups — 활성 조 목록. 승인 교인 전용.
TODO(Phase 2): 조 생성·조원 배정·조장 지정(관리자), 기수 변경 이력, 조별 대화방 자동 동기화,
설교 등록·나눔 질문·조별 댓글(sermons).
"""
from fastapi import APIRouter
from sqlalchemy import select

from app.api.deps import ApprovedUserDep, SessionDep
from app.modules.cell_groups.models import CellGroup

router = APIRouter(prefix="/api/v1/cell-groups", tags=["cell_groups"])


@router.get("")
async def list_cell_groups(session: SessionDep, _user: ApprovedUserDep):
    rows = (
        await session.execute(
            select(CellGroup).where(CellGroup.active.is_(True)).order_by(CellGroup.name)
        )
    ).scalars().all()
    return {"items": [{"id": g.id, "name": g.name, "term": g.term} for g in rows]}
