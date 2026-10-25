"""공동의회 API (FR-ASM-*).

GET /api/v1/assemblies — 공동의회 목록. 정회원(is_full_member) 또는 담임목사·시스템 관리자·서기만.
TODO(Phase 2): 생성·소집 공고, 안건·첨부, 출석 체크·정족수 표시, 거수 결과 입력, 회의록 버전·확정.
"""
from fastapi import APIRouter, HTTPException
from sqlalchemy import select

from app.api.deps import ApprovedUserDep, SessionDep
from app.modules.assemblies.models import Assembly
from app.modules.members.models import Member
from app.modules.members.service import get_user_roles

router = APIRouter(prefix="/api/v1/assemblies", tags=["assemblies"])


async def _ensure_assembly_access(session, user) -> None:
    roles = await get_user_roles(session, user)
    if roles & {"pastor", "sysadmin", "clerk"}:
        return
    member = await session.get(Member, user.member_id) if user.member_id else None
    if member is None or not member.is_full_member:
        raise HTTPException(status_code=403, detail="정회원만 열람할 수 있어요")


@router.get("")
async def list_assemblies(session: SessionDep, user: ApprovedUserDep):
    await _ensure_assembly_access(session, user)
    rows = (
        await session.execute(select(Assembly).order_by(Assembly.held_at.desc()))
    ).scalars().all()
    return {
        "items": [
            {"id": a.id, "title": a.title, "held_at": a.held_at.isoformat(), "status": a.status}
            for a in rows
        ]
    }
