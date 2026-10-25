"""메시지 단위 작업: 이모지 반응, 소프트 삭제, 대화 내 검색."""
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.api.blocks import blocked_user_ids
from app.api.deps import SessionDep, SettingsDep, UserDep, get_redis
from app.models import (
    ConversationMember,
    Message,
    MessageReaction,
    User,
    new_ulid,
    utcnow,
)
from app.services.messages import NotAMemberError, get_member_ids, send_message
from app.services.reactions import (
    reactions_for_message,
    reactions_for_messages,
    reply_previews_for_messages,
)
from app.ws.fanout import publish_to_users
from app.ws.protocol import envelope, message_payload

router = APIRouter(tags=["messages"])


class ReactionIn(BaseModel):
    emoji: str = Field(min_length=1, max_length=16)


class MessageEditIn(BaseModel):
    text: str = Field(min_length=1, max_length=4000)


class MessageForwardIn(BaseModel):
    conversation_id: str


async def _message_for_member(session, message_id: str, user_id: str) -> Message:
    """메시지를 가져오고 그 대화의 멤버인지 ACL 확인. 아니면 404/403."""
    msg = await session.get(Message, message_id)
    if msg is None:
        raise HTTPException(status_code=404, detail="message not found")
    member = await session.get(ConversationMember, (msg.conversation_id, user_id))
    if member is None:
        raise HTTPException(status_code=403, detail="not a member")
    return msg


async def _publish_reaction_update(session, redis, msg: Message) -> list[dict]:
    reactions = await reactions_for_message(session, msg.id)
    member_ids = await get_member_ids(session, msg.conversation_id)
    await publish_to_users(
        redis,
        member_ids,
        envelope(
            "reaction.update",
            msg.conversation_id,
            {
                "message_id": msg.id,
                "conversation_id": msg.conversation_id,
                "reactions": reactions,
            },
        ),
    )
    return reactions


@router.post("/messages/{message_id}/reactions", status_code=201)
async def add_reaction(
    message_id: str,
    body: ReactionIn,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    msg = await _message_for_member(session, message_id, user.id)
    existing = (
        await session.execute(
            select(MessageReaction).where(
                MessageReaction.message_id == message_id,
                MessageReaction.user_id == user.id,
                MessageReaction.emoji == body.emoji,
            )
        )
    ).scalars().first()
    if existing is None:
        session.add(
            MessageReaction(
                id=new_ulid(),
                message_id=message_id,
                user_id=user.id,
                emoji=body.emoji,
            )
        )
        await session.commit()
    reactions = await _publish_reaction_update(session, redis, msg)
    return {"reactions": reactions}


@router.delete("/messages/{message_id}/reactions/{emoji}", status_code=204)
async def remove_reaction(
    message_id: str,
    emoji: str,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    msg = await _message_for_member(session, message_id, user.id)
    existing = (
        await session.execute(
            select(MessageReaction).where(
                MessageReaction.message_id == message_id,
                MessageReaction.user_id == user.id,
                MessageReaction.emoji == emoji,
            )
        )
    ).scalars().first()
    if existing is not None:
        await session.delete(existing)
        await session.commit()
    await _publish_reaction_update(session, redis, msg)
    return None


@router.delete("/messages/{message_id}", status_code=204)
async def delete_message(
    message_id: str,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    msg = await _message_for_member(session, message_id, user.id)
    if msg.sender_id != user.id:
        raise HTTPException(status_code=403, detail="only sender can delete")
    if msg.deleted_at is None:
        msg.deleted_at = utcnow()
        await session.commit()
    member_ids = await get_member_ids(session, msg.conversation_id)
    await publish_to_users(
        redis,
        member_ids,
        envelope(
            "message.deleted",
            msg.conversation_id,
            {"message_id": msg.id, "conversation_id": msg.conversation_id},
        ),
    )
    return None


@router.patch("/messages/{message_id}")
async def edit_message(
    message_id: str,
    body: MessageEditIn,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    """메시지 본문 편집 — 발신자만, 삭제되지 않은 메시지만. edited_at 갱신 후 팬아웃."""
    msg = await _message_for_member(session, message_id, user.id)
    if msg.sender_id != user.id:
        raise HTTPException(status_code=403, detail="only sender can edit")
    if msg.deleted_at is not None:
        raise HTTPException(status_code=409, detail="cannot edit deleted message")

    # content는 JSON 컬럼 — 새 dict로 재할당해야 SQLAlchemy가 변경을 감지한다.
    content = dict(msg.content or {})
    content["text"] = body.text
    msg.content = content
    msg.edited_at = utcnow()
    await session.commit()
    await session.refresh(msg)

    member_ids = await get_member_ids(session, msg.conversation_id)
    await publish_to_users(
        redis,
        member_ids,
        envelope(
            "message.edited",
            msg.conversation_id,
            {
                "message_id": msg.id,
                "conversation_id": msg.conversation_id,
                "content": msg.content,
                "edited": True,
            },
        ),
    )
    return message_payload(msg, user)


@router.post("/messages/{message_id}/forward", status_code=201)
async def forward_message(
    message_id: str,
    body: MessageForwardIn,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    """원본 메시지를 대상 대화로 전달. 원작성자 nickname을 content.forwarded_from에 실어
    send_message로 새 메시지를 만든다(팬아웃·봇 트리거 재사용)."""
    msg = await _message_for_member(session, message_id, user.id)
    if msg.deleted_at is not None:
        raise HTTPException(status_code=409, detail="cannot forward deleted message")

    original_sender = await session.get(User, msg.sender_id)
    content = dict(msg.content or {})
    # 이미 전달된 메시지면 원 출처를 유지(체인 방지).
    content.setdefault(
        "forwarded_from",
        original_sender.nickname if original_sender else "",
    )
    try:
        new_msg, _created = await send_message(
            session,
            redis,
            settings,
            conversation_id=body.conversation_id,
            sender=user,
            content=content,
        )
    except NotAMemberError:
        raise HTTPException(status_code=403, detail="not a member")
    return message_payload(new_msg, user)


# 가족 규모라 대화별 메시지 수가 적어, 최신순 일정 수를 로드해 파이썬에서
# 대소문자 무시 부분일치 필터 — PG/sqlite 양쪽에서 동일하게 동작(cross-DB).
SEARCH_SCAN_LIMIT = 1000


@router.get("/conversations/{conversation_id}/messages/search")
async def search_messages(
    conversation_id: str,
    session: SessionDep,
    user: UserDep,
    q: str = Query(min_length=1),
    limit: int = Query(default=30, le=100),
):
    member = await session.get(ConversationMember, (conversation_id, user.id))
    if member is None:
        raise HTTPException(status_code=403, detail="not a member")

    rows = (
        await session.execute(
            select(Message, User)
            .join(User, User.id == Message.sender_id)
            .where(
                Message.conversation_id == conversation_id,
                Message.deleted_at.is_(None),
            )
            .order_by(Message.id.desc())
            .limit(SEARCH_SCAN_LIMIT)
        )
    ).all()

    # IMP-37: 차단 상대가 보낸 메시지는 검색 결과에서도 소프트 숨김.
    blocked = await blocked_user_ids(session, user.id)
    needle = q.lower()
    matched = []
    for m, u in rows:
        if m.sender_id in blocked:
            continue
        text = (m.content or {}).get("text") or ""
        if needle in text.lower():
            matched.append((m, u))
        if len(matched) >= limit:
            break

    msgs = [m for m, _ in matched]
    reactions = await reactions_for_messages(session, [m.id for m in msgs])
    previews = await reply_previews_for_messages(session, msgs)
    return {
        "messages": [
            message_payload(
                m, u, reactions=reactions.get(m.id, []), reply_preview=previews.get(m.id)
            )
            for m, u in matched
        ]
    }
