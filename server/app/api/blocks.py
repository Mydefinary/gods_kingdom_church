"""사용자 차단(Block) API — BL-26.

특정 사용자를 차단하면:
  - 차단 상대가 보낸 DM 요청은 자동 거부/무시(요청 생성 시 차단 확인).
  - 차단 상대와의 신규 1:1 DM 개설을 막는다.
  - IMP-37: 이미 개설된 대화(1:1·그룹)에서도 차단 상대가 보낸 메시지를
    요청자 시점 조회 결과에서 소프트 숨김(메시지 자체는 삭제하지 않음).

본인 차단은 400. 멱등 차단(이미 차단이면 그대로 성공). IDOR: blocker는 항상 본인.
"""
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel
from sqlalchemy import or_, select

from app.api.deps import SessionDep, UserDep
from app.models import User, UserBlock

blocks_router = APIRouter(prefix="/blocks", tags=["blocks"])


async def is_blocked_between(session, a_id: str, b_id: str) -> bool:
    """둘 중 어느 방향으로든 차단이 걸려 있으면 True (양방향 차단 확인)."""
    row = (
        await session.execute(
            select(UserBlock.id).where(
                or_(
                    (UserBlock.blocker_user_id == a_id)
                    & (UserBlock.blocked_user_id == b_id),
                    (UserBlock.blocker_user_id == b_id)
                    & (UserBlock.blocked_user_id == a_id),
                )
            )
        )
    ).first()
    return row is not None


async def blocked_user_ids(session, user_id: str) -> set[str]:
    """user_id와 차단 관계(어느 방향이든)에 있는 모든 상대 user_id 집합.

    IMP-37 메시지 소프트 숨김용 — 요청당 1회 조회해 set으로 메모리 필터링한다
    (메시지마다 쿼리 금지). 양방향: 내가 차단했거나 나를 차단한 상대를 모두 포함.
    봇은 차단 대상이 아니고 본인 차단은 막혀 있어, 이 집합엔 봇/본인이 들어오지 않는다.
    """
    rows = (
        await session.execute(
            select(UserBlock.blocker_user_id, UserBlock.blocked_user_id).where(
                or_(
                    UserBlock.blocker_user_id == user_id,
                    UserBlock.blocked_user_id == user_id,
                )
            )
        )
    ).all()
    out: set[str] = set()
    for blocker_id, blocked_id in rows:
        other = blocked_id if blocker_id == user_id else blocker_id
        out.add(other)
    out.discard(user_id)
    return out


class BlockIn(BaseModel):
    user_id: str


@blocks_router.post("", status_code=201)
async def create_block(body: BlockIn, session: SessionDep, user: UserDep):
    """상대를 차단. 본인 차단은 400. 이미 차단이면 멱등하게 성공 반환."""
    if body.user_id == user.id:
        raise HTTPException(status_code=400, detail="cannot block yourself")
    target = await session.get(User, body.user_id)
    if target is None:
        raise HTTPException(status_code=404, detail="user not found")

    existing = (
        await session.execute(
            select(UserBlock).where(
                UserBlock.blocker_user_id == user.id,
                UserBlock.blocked_user_id == body.user_id,
            )
        )
    ).scalars().first()
    if existing is not None:
        return {"status": "blocked", "blocked_user_id": body.user_id}

    session.add(UserBlock(blocker_user_id=user.id, blocked_user_id=body.user_id))
    await session.commit()
    return {"status": "blocked", "blocked_user_id": body.user_id}


@blocks_router.delete("/{user_id}", status_code=204)
async def delete_block(user_id: str, session: SessionDep, user: UserDep):
    """차단 해제. 본인이 건 차단만 해제 가능(없으면 멱등하게 204)."""
    existing = (
        await session.execute(
            select(UserBlock).where(
                UserBlock.blocker_user_id == user.id,
                UserBlock.blocked_user_id == user_id,
            )
        )
    ).scalars().first()
    if existing is not None:
        await session.delete(existing)
        await session.commit()
    return None


@blocks_router.get("")
async def list_blocks(session: SessionDep, user: UserDep):
    """내가 차단한 사용자 목록."""
    rows = (
        await session.execute(
            select(UserBlock, User)
            .join(User, User.id == UserBlock.blocked_user_id)
            .where(UserBlock.blocker_user_id == user.id)
            .order_by(UserBlock.created_at.desc())
        )
    ).all()
    out = [
        {
            "user_id": blk.blocked_user_id,
            "nickname": u.nickname,
            "avatar_url": f"/users/{u.id}/photo" if u.avatar_path else None,
            "created_at": blk.created_at.isoformat() if blk.created_at else None,
        }
        for blk, u in rows
    ]
    return {"blocks": out}
