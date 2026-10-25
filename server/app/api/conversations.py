from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import func, or_, select

from app.api.blocks import blocked_user_ids, is_blocked_between
from app.api.deps import SessionDep, SettingsDep, UserDep, get_redis
from app.models import (
    Conversation,
    ConversationMember,
    ConversationRequest,
    Message,
    MessageRead,
    User,
)
from app.services.bot import MAIN_BOT_KEY, ensure_bot_user, get_assistant_bot
from app.services.messages import NotAMemberError, get_member_ids, send_message
from app.services.reactions import reactions_for_messages, reply_previews_for_messages
from app.ws.fanout import publish_to_users
from app.ws.protocol import MessageContent, envelope, message_payload

router = APIRouter(prefix="/conversations", tags=["conversations"])


class ConversationCreate(BaseModel):
    type: str = Field(pattern="^(dm|group)$")
    member_ids: list[str] = Field(min_length=1)
    title: str | None = None


class MessageSendIn(BaseModel):
    client_msg_id: str = Field(min_length=1, max_length=36)
    content: MessageContent
    reply_to: str | None = None


class PinIn(BaseModel):
    message_id: str


class ConversationStateIn(BaseModel):
    muted: bool | None = None
    pinned: bool | None = None
    archived: bool | None = None


class AssistantAddIn(BaseModel):
    assistant_key: str


async def _payload_for_message_id(session, message_id: str | None) -> dict | None:
    """message_id의 message_payload(발신자 포함) 또는 None. 고정 메시지 렌더용."""
    if not message_id:
        return None
    row = (
        await session.execute(
            select(Message, User)
            .join(User, User.id == Message.sender_id)
            .where(Message.id == message_id)
        )
    ).first()
    if row is None:
        return None
    return message_payload(row[0], row[1])


async def _require_membership(session, conversation_id: str, user_id: str) -> None:
    member = await session.get(ConversationMember, (conversation_id, user_id))
    if member is None:
        raise HTTPException(status_code=403, detail="not a member")


@router.get("")
async def list_conversations(session: SessionDep, user: UserDep):
    rows = (
        await session.execute(
            select(Conversation, ConversationMember)
            .join(ConversationMember, ConversationMember.conversation_id == Conversation.id)
            .where(ConversationMember.user_id == user.id)
        )
    ).all()

    # IMP-37: 대화 목록의 마지막 메시지 미리보기에서도 차단 상대 발신은 숨긴다.
    blocked = await blocked_user_ids(session, user.id)

    # 1차 패스: 대화별 데이터 수집. 마지막 메시지는 한 번에 모아 답장 미리보기를 배치 조회.
    entries: list[dict] = []
    last_messages: list[Message] = []
    for conv, member in rows:
        # 차단 상대가 보낸 메시지는 건너뛰고 그 이전의 보이는 메시지를 미리보기로 사용.
        last = (
            await session.execute(
                select(Message, User)
                .join(User, User.id == Message.sender_id)
                .where(
                    Message.conversation_id == conv.id,
                    Message.sender_id.notin_(blocked) if blocked else True,
                )
                .order_by(Message.id.desc())
                .limit(1)
            )
        ).first()
        if last is not None:
            last_messages.append(last[0])
        avatar_url = None
        peer = None
        assistant_key = None
        if conv.type == "bot_dm":
            bot = (
                await session.execute(
                    select(User)
                    .join(
                        ConversationMember,
                        ConversationMember.user_id == User.id,
                    )
                    .where(
                        ConversationMember.conversation_id == conv.id,
                        User.is_bot.is_(True),
                    )
                    .limit(1)
                )
            ).scalars().first()
            if bot is not None and bot.assistant_key:
                assistant_key = bot.assistant_key
        elif conv.type == "dm":
            # IMP-56/57: DM 상대(사람) 정보·아바타. 봇이 아닌 다른 멤버 1명.
            peer_user = (
                await session.execute(
                    select(User)
                    .join(
                        ConversationMember,
                        ConversationMember.user_id == User.id,
                    )
                    .where(
                        ConversationMember.conversation_id == conv.id,
                        User.is_bot.is_(False),
                        User.id != user.id,
                    )
                    .limit(1)
                )
            ).scalars().first()
            if peer_user is not None:
                peer_avatar = (
                    f"/users/{peer_user.id}/photo" if peer_user.avatar_path else None
                )
                peer = {
                    "user_id": peer_user.id,
                    "nickname": peer_user.nickname,
                    "avatar_url": peer_avatar,
                }
                if peer_avatar:
                    avatar_url = peer_avatar

        read = await session.get(MessageRead, (conv.id, user.id))
        last_read_id = read.last_read_message_id if read else ""
        unread = (
            await session.execute(
                select(func.count())
                .select_from(Message)
                .where(
                    Message.conversation_id == conv.id,
                    Message.sender_id != user.id,
                    Message.id > last_read_id,
                    # 숨긴 메시지는 안 읽음 수에도 반영하지 않음(목록 일관성).
                    Message.sender_id.notin_(blocked) if blocked else True,
                )
            )
        ).scalar_one()
        entries.append(
            {
                "conv": conv,
                "member": member,
                "last": last,
                "avatar_url": avatar_url,
                "peer": peer,
                "assistant_key": assistant_key,
                "unread": unread,
                "pinned_message": await _payload_for_message_id(
                    session, conv.pinned_message_id
                ),
            }
        )

    # IMP-58: 마지막 메시지들의 답장 미리보기를 한 번에 조회(N+1 방지).
    previews = await reply_previews_for_messages(session, last_messages)

    out = []
    for e in entries:
        conv = e["conv"]
        member = e["member"]
        last = e["last"]
        last_message = None
        if last is not None:
            last_message = message_payload(
                last[0], last[1], reply_preview=previews.get(last[0].id)
            )
        item = {
            "id": conv.id,
            "type": conv.type,
            "title": conv.title,
            "avatar_url": e["avatar_url"],
            "last_message": last_message,
            "unread_count": e["unread"],
            # 호출자(멤버)별 텔레그램형 상태
            "muted": member.muted,
            "pinned": member.pinned,
            "archived": member.archived,
            "pinned_message": e["pinned_message"],
        }
        if e["peer"] is not None:
            item["peer"] = e["peer"]
        if e["assistant_key"] is not None:
            item["assistant_key"] = e["assistant_key"]
        out.append(item)
    # 고정(pinned) 대화 먼저, 그 안에서는 기존 최신순(마지막 메시지 id 내림차순).
    out.sort(
        key=lambda c: (
            c["pinned"],
            (c["last_message"] or {}).get("message_id", ""),
        ),
        reverse=True,
    )
    return {"conversations": out}


async def _dm_direct_allowed(session, requester_id: str, target: User) -> bool:
    """POST /conversations 로 상대 승인 없이 곧장 DM을 만들 수 있는지 판정.

    정상 DM 경로(contacts/dm_requests)와 동일한 승인 정책:
      - 상대 allow_all_dm == True → 허용.
      - 이미 둘 사이 DM이 있거나 수락된 대화 요청이 있으면 허용(재개설/멱등).
      - 그 외(상대 OFF·미요청)는 불허 → 호출자는 /dm-requests 로 요청을 보내야 한다.
    """
    if target.allow_all_dm:
        return True
    from app.api.dm_requests import get_or_create_dm_if_exists

    if await get_or_create_dm_if_exists(session, requester_id, target.id) is not None:
        return True
    accepted = (
        await session.execute(
            select(ConversationRequest.id).where(
                ConversationRequest.status == "accepted",
                or_(
                    (ConversationRequest.requester_id == requester_id)
                    & (ConversationRequest.target_id == target.id),
                    (ConversationRequest.requester_id == target.id)
                    & (ConversationRequest.target_id == requester_id),
                ),
            )
        )
    ).first()
    return accepted is not None


@router.post("", status_code=201)
async def create_conversation(body: ConversationCreate, session: SessionDep, user: UserDep):
    member_ids = set(body.member_ids) | {user.id}
    if body.type == "dm" and len(member_ids) != 2:
        raise HTTPException(status_code=422, detail="dm requires exactly one other member")
    users = (await session.execute(select(User.id).where(User.id.in_(member_ids)))).scalars().all()
    if set(users) != member_ids:
        raise HTTPException(status_code=422, detail="unknown member")

    others = [uid for uid in member_ids if uid != user.id]

    # 차단 가드: 생성자와 차단관계인 상대와는 대화를 만들 수 없다(양방향).
    for other_id in others:
        if await is_blocked_between(session, user.id, other_id):
            raise HTTPException(status_code=403, detail="blocked")

    # DM 승인 우회 방지: 정상 DM 경로와 동일한 승인 정책을 적용한다.
    if body.type == "dm":
        target = await session.get(User, others[0])
        if target is None:
            raise HTTPException(status_code=422, detail="unknown member")
        if not await _dm_direct_allowed(session, user.id, target):
            raise HTTPException(
                status_code=403,
                detail="상대의 승인이 필요해요. 대화 요청을 보내주세요.",
            )

    conv = Conversation(type=body.type, title=body.title)
    session.add(conv)
    await session.flush()
    for uid in member_ids:
        role = "owner" if uid == user.id else "member"
        session.add(ConversationMember(conversation_id=conv.id, user_id=uid, role=role))
    await session.commit()
    return {"id": conv.id, "type": conv.type, "title": conv.title}


@router.post("/self")
async def get_or_create_self_conversation(session: SessionDep, user: UserDep):
    """'나와의 채팅방'(self) get-or-create.

    멤버는 호출자 단독, 봇 미포함 — 봇 자동응답이 트리거되지 않는다.
    이미 존재하면 200으로 그대로 반환(멱등), 없으면 새로 만들어 200 반환.
    """
    existing = (
        await session.execute(
            select(Conversation)
            .join(ConversationMember, ConversationMember.conversation_id == Conversation.id)
            .where(ConversationMember.user_id == user.id, Conversation.type == "self")
            .limit(1)
        )
    ).scalars().first()
    if existing is not None:
        return {"id": existing.id, "type": existing.type, "title": existing.title}

    conv = Conversation(type="self", title=None)
    session.add(conv)
    await session.flush()
    session.add(ConversationMember(conversation_id=conv.id, user_id=user.id, role="owner"))
    await session.commit()
    return {"id": conv.id, "type": conv.type, "title": conv.title}


@router.get("/{conversation_id}/messages")
async def list_messages(
    conversation_id: str,
    session: SessionDep,
    user: UserDep,
    after: str | None = Query(default=None, description="이 ULID 이후(오름차순) — 갭 복구용"),
    before: str | None = Query(default=None, description="이 ULID 이전(내림차순) — 과거 히스토리 로딩용"),
    limit: int = Query(default=50, le=200),
):
    await _require_membership(session, conversation_id, user.id)
    q = (
        select(Message, User)
        .join(User, User.id == Message.sender_id)
        .where(Message.conversation_id == conversation_id)
    )
    if after is not None:
        q = q.where(Message.id > after).order_by(Message.id.asc())
    elif before is not None:
        q = q.where(Message.id < before).order_by(Message.id.desc())
    else:
        q = q.order_by(Message.id.desc())
    rows = (await session.execute(q.limit(limit))).all()
    # IMP-37: 차단 상대가 보낸 메시지는 요청자 시점에서 소프트 숨김.
    blocked = await blocked_user_ids(session, user.id)
    if blocked:
        rows = [(m, u) for m, u in rows if m.sender_id not in blocked]
    msgs = [m for m, _ in rows]
    reactions = await reactions_for_messages(session, [m.id for m in msgs])
    previews = await reply_previews_for_messages(session, msgs)
    return {
        "messages": [
            message_payload(
                m, u, reactions=reactions.get(m.id, []), reply_preview=previews.get(m.id)
            )
            for m, u in rows
        ]
    }


@router.post("/{conversation_id}/messages", status_code=201)
async def post_message(
    conversation_id: str,
    body: MessageSendIn,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    """WS 불가 환경 폴백 전송 (공유 시트 등). WS와 동일한 send_message 경로."""
    try:
        msg, _created = await send_message(
            session,
            redis,
            settings,
            conversation_id=conversation_id,
            sender=user,
            content=body.content.model_dump(exclude_none=True),
            client_msg_id=body.client_msg_id,
            reply_to=body.reply_to,
        )
    except NotAMemberError:
        raise HTTPException(status_code=403, detail="not a member")
    return message_payload(msg, user)


@router.post("/{conversation_id}/pin")
async def pin_message(
    conversation_id: str,
    body: PinIn,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    """대화 고정 메시지 설정 — 멤버 누구나. WS conversation.pinned 팬아웃."""
    await _require_membership(session, conversation_id, user.id)
    conv = await session.get(Conversation, conversation_id)
    if conv is None:
        raise HTTPException(status_code=404, detail="conversation not found")
    target = await session.get(Message, body.message_id)
    if target is None or target.conversation_id != conversation_id:
        raise HTTPException(status_code=404, detail="message not found in conversation")
    conv.pinned_message_id = body.message_id
    await session.commit()

    member_ids = await get_member_ids(session, conversation_id)
    await publish_to_users(
        redis,
        member_ids,
        envelope(
            "conversation.pinned",
            conversation_id,
            {"conversation_id": conversation_id, "message_id": body.message_id},
        ),
    )
    return {"conversation_id": conversation_id, "message_id": body.message_id}


@router.delete("/{conversation_id}/pin", status_code=204)
async def unpin_message(
    conversation_id: str,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    """대화 고정 해제."""
    await _require_membership(session, conversation_id, user.id)
    conv = await session.get(Conversation, conversation_id)
    if conv is None:
        raise HTTPException(status_code=404, detail="conversation not found")
    conv.pinned_message_id = None
    await session.commit()

    member_ids = await get_member_ids(session, conversation_id)
    await publish_to_users(
        redis,
        member_ids,
        envelope(
            "conversation.pinned",
            conversation_id,
            {"conversation_id": conversation_id, "message_id": None},
        ),
    )
    return None


@router.get("/{conversation_id}/members")
async def list_members(
    conversation_id: str,
    session: SessionDep,
    user: UserDep,
):
    """대화 멤버 목록 (멤버십 검증)."""
    await _require_membership(session, conversation_id, user.id)
    rows = (
        await session.execute(
            select(User, ConversationMember)
            .join(ConversationMember, ConversationMember.user_id == User.id)
            .where(ConversationMember.conversation_id == conversation_id)
        )
    ).all()
    members = []
    for u, m in rows:
        entry = {
            "user_id": u.id,
            "nickname": u.nickname,
            "is_bot": u.is_bot,
            "role": m.role,
        }
        if u.is_bot and u.assistant_key:
            entry["assistant_key"] = u.assistant_key
        members.append(entry)
    return {"members": members}


@router.post("/{conversation_id}/assistants", status_code=201)
async def add_assistant(
    conversation_id: str,
    body: AssistantAddIn,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    """그룹/DM에 교회 도우미 봇 추가(Slack 봇형). bot_dm 불가. 봇은 'main' 하나뿐."""
    await _require_membership(session, conversation_id, user.id)

    conv = await session.get(Conversation, conversation_id)
    if conv is None:
        raise HTTPException(status_code=404, detail="conversation not found")
    if conv.type not in ("group", "dm"):
        raise HTTPException(status_code=422, detail="assistants can only be added to group or dm")
    if body.assistant_key != MAIN_BOT_KEY:
        raise HTTPException(status_code=404, detail="unknown assistant_key")

    bot = await get_assistant_bot(session, MAIN_BOT_KEY)
    if bot is None:
        bot = await ensure_bot_user(session, settings)

    existing = await session.get(ConversationMember, (conversation_id, bot.id))
    if existing is None:
        session.add(
            ConversationMember(conversation_id=conversation_id, user_id=bot.id, role="assistant")
        )
        await session.commit()
        join_text = (
            f"{settings.bot_nickname}가 이 대화에 참여했어요. "
            f"저를 부르려면 '@{settings.bot_nickname}'으로 말씀해 주세요."
        )
        await send_message(
            session,
            redis,
            settings,
            conversation_id=conversation_id,
            sender=bot,
            content={"type": "text", "text": join_text},
        )
    else:
        await session.commit()

    return {"ok": True, "assistant_key": body.assistant_key}


@router.delete("/{conversation_id}/assistants/{assistant_key}", status_code=204)
async def remove_assistant(
    conversation_id: str,
    assistant_key: str,
    session: SessionDep,
    user: UserDep,
):
    """그룹/DM에서 비서 제거."""
    await _require_membership(session, conversation_id, user.id)

    bot = await get_assistant_bot(session, assistant_key)
    if bot is None:
        raise HTTPException(status_code=404, detail="assistant bot not found")

    member = await session.get(ConversationMember, (conversation_id, bot.id))
    if member is None:
        raise HTTPException(status_code=404, detail="assistant not in conversation")

    await session.delete(member)
    await session.commit()
    return None


@router.patch("/{conversation_id}/state")
async def update_conversation_state(
    conversation_id: str,
    body: ConversationStateIn,
    session: SessionDep,
    user: UserDep,
):
    """호출자의 ConversationMember 상태(muted/pinned/archived) 부분 갱신."""
    member = await session.get(ConversationMember, (conversation_id, user.id))
    if member is None:
        raise HTTPException(status_code=403, detail="not a member")
    if body.muted is not None:
        member.muted = body.muted
    if body.pinned is not None:
        member.pinned = body.pinned
    if body.archived is not None:
        member.archived = body.archived
    await session.commit()
    return {"muted": member.muted, "pinned": member.pinned, "archived": member.archived}
