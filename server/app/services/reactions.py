"""반응(이모지)·답장 미리보기 조립 헬퍼. 목록 조회 N+1 방지."""
from collections import OrderedDict, defaultdict
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import Message, MessageReaction, User


async def reactions_for_messages(
    session: AsyncSession, message_ids: list[str]
) -> dict[str, list[dict[str, Any]]]:
    """주어진 message_id들의 반응을 한 번에 묶어 반환.

    반환: {message_id: [{"emoji": str, "user_ids": [str, ...]}]}.
    emoji는 처음 등장 순서, user_ids는 created_at(=ULID 시간순) 순서를 유지한다.
    """
    if not message_ids:
        return {}
    rows = (
        await session.execute(
            select(MessageReaction)
            .where(MessageReaction.message_id.in_(message_ids))
            .order_by(MessageReaction.id.asc())
        )
    ).scalars().all()

    # {message_id: OrderedDict{emoji: [user_id, ...]}}
    grouped: dict[str, "OrderedDict[str, list[str]]"] = defaultdict(OrderedDict)
    for r in rows:
        by_emoji = grouped[r.message_id]
        by_emoji.setdefault(r.emoji, []).append(r.user_id)

    return {
        mid: [{"emoji": emoji, "user_ids": uids} for emoji, uids in by_emoji.items()]
        for mid, by_emoji in grouped.items()
    }


async def reactions_for_message(
    session: AsyncSession, message_id: str
) -> list[dict[str, Any]]:
    return (await reactions_for_messages(session, [message_id])).get(message_id, [])


async def reply_previews_for_messages(
    session: AsyncSession, messages: list[Message]
) -> dict[str, dict[str, Any]]:
    """reply_to가 가리키는 원문의 {nickname, text}를 message_id별로 반환.

    text는 content.text 80자 컷. 원문이 삭제됐으면 "삭제된 메시지".
    """
    parent_ids = {m.reply_to for m in messages if m.reply_to}
    if not parent_ids:
        return {}
    rows = (
        await session.execute(
            select(Message, User)
            .join(User, User.id == Message.sender_id)
            .where(Message.id.in_(parent_ids))
        )
    ).all()
    by_parent: dict[str, dict[str, Any]] = {}
    for parent, sender in rows:
        by_parent[parent.id] = _preview(parent, sender)

    out: dict[str, dict[str, Any]] = {}
    for m in messages:
        if m.reply_to and m.reply_to in by_parent:
            out[m.id] = by_parent[m.reply_to]
    return out


def _preview(parent: Message, sender: User) -> dict[str, Any]:
    if parent.deleted_at is not None:
        text = "삭제된 메시지"
    else:
        text = (parent.content or {}).get("text") or ""
        if len(text) > 80:
            text = text[:80]
    return {"nickname": sender.nickname, "text": text}


async def reply_preview_for_message(
    session: AsyncSession, message: Message
) -> dict[str, Any] | None:
    return (await reply_previews_for_messages(session, [message])).get(message.id)
