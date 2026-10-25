"""메시지 생성·팬아웃·봇 트리거의 단일 경로 (REST 폴백과 WS가 공유)."""
import asyncio
import re

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.models import AiJob, Conversation, ConversationMember, Device, Message, User
from app.push.fcm import fcm_configured, send_push
from app.ws.fanout import publish_to_users
from app.ws.protocol import MAX_MESSAGE_TEXT, envelope, message_payload

_URL_RE = re.compile(r"https?://\S+")

# BL-72: fire-and-forget 푸시 태스크 레퍼런스 보관 — 강참조가 없으면 GC가 실행 중
# 태스크를 수거해 푸시가 유실될 수 있다. 완료 시 done 콜백으로 집합에서 제거한다.
_push_tasks: set[asyncio.Task] = set()


class NotAMemberError(Exception):
    pass


async def get_member_ids(session: AsyncSession, conversation_id: str) -> list[str]:
    rows = await session.execute(
        select(ConversationMember.user_id).where(ConversationMember.conversation_id == conversation_id)
    )
    return [r[0] for r in rows]


async def send_message(
    session: AsyncSession,
    redis,
    settings: Settings,
    *,
    conversation_id: str,
    sender: User,
    content: dict,
    client_msg_id: str | None = None,
    reply_to: str | None = None,
) -> tuple[Message, bool]:
    """메시지를 저장하고 팬아웃한다. 반환: (message, created). 멱등 재전송이면 created=False."""
    conv = await session.get(Conversation, conversation_id)
    if conv is None:
        raise NotAMemberError(conversation_id)
    member_ids = await get_member_ids(session, conversation_id)
    if sender.id not in member_ids:
        raise NotAMemberError(conversation_id)

    # BL-65: 사용자 발신 텍스트 상한(방어적 이중화). WS는 ValueError→INVALID_PAYLOAD,
    # REST는 입력 모델 422가 선행하지만, 검증을 우회한 호출도 여기서 거부한다.
    # 봇 발신(카드·요약이 길 수 있는 신뢰 경로)은 예외 없이 통과시킨다.
    if not sender.is_bot:
        text = content.get("text")
        if isinstance(text, str) and len(text) > MAX_MESSAGE_TEXT:
            raise ValueError(f"message text exceeds {MAX_MESSAGE_TEXT} chars")

    if client_msg_id:
        existing = (
            await session.execute(
                select(Message).where(
                    Message.sender_id == sender.id, Message.client_msg_id == client_msg_id
                )
            )
        ).scalars().first()
        if existing is not None:
            return existing, False

    msg = Message(
        conversation_id=conversation_id,
        sender_id=sender.id,
        content=content,
        client_msg_id=client_msg_id,
        reply_to=reply_to,
    )
    session.add(msg)
    await session.commit()
    await session.refresh(msg)

    reply_preview = None
    if reply_to:
        from app.services.reactions import reply_preview_for_message

        reply_preview = await reply_preview_for_message(session, msg)

    # 차단 대칭(IMP-37 소프트숨김과 대칭): 발신자와 차단관계인 수신자는 WS 팬아웃·FCM
    # 푸시 대상에서 제외한다(차단 상대가 실시간/푸시로 발신자 메시지를 받지 않게). 봇 발신은
    # 제외 대상이 아니다(신뢰 경로). 차단 조회는 대화당 1회 배치.
    fanout_ids = member_ids
    if not sender.is_bot:
        from app.api.blocks import blocked_user_ids

        blocked = await blocked_user_ids(session, sender.id)
        if blocked:
            fanout_ids = [m for m in member_ids if m not in blocked]

    await publish_to_users(
        redis,
        fanout_ids,
        envelope(
            "message.new",
            conversation_id,
            message_payload(msg, sender, reactions=[], reply_preview=reply_preview),
        ),
    )
    await _push_to_offline_members(session, settings, sender, fanout_ids, content)

    if not sender.is_bot and await _should_trigger_bot(session, conv, content, member_ids, settings):
        await _enqueue_bot_job(session, redis, settings, msg)

    return msg, True


def _preview_text(content: dict) -> str:
    if content.get("text"):
        return content["text"]
    kind = content.get("type")
    if kind == "image":
        return "📷 사진"
    if kind == "album":
        n = len(content.get("attachment_ids") or [])
        return f"📷 사진 {n}장" if n else "📷 사진"
    if kind == "card":
        return (content.get("card") or {}).get("fallback_text") or "카드"
    return "새 메시지"


async def filter_push_targets(
    session: AsyncSession,
    sender: User,
    targets: list[str],
) -> list[str]:
    """푸시 대상 필터 훅. 세바스찬의 비서별 푸시 끄기(UserAssistantSettings)는 제거했다.

    방별 알림 끄기(FR-MSG-04)는 ConversationMember.muted로 처리하며 여기서는 그대로 반환한다.
    """
    return targets


async def _push_to_offline_members(
    session: AsyncSession, settings: Settings, sender: User, member_ids: list[str], content: dict
) -> None:
    """발신자 외 멤버 디바이스로 FCM 발송 (fire-and-forget).

    presence를 프로세스 간 추적하지 않으므로 MVP는 전원 발송 — 앱이 포그라운드면
    클라이언트가 알림을 숨긴다. FCM 미설정이면 no-op.
    """
    if not fcm_configured(settings):
        return
    targets = [m for m in member_ids if m != sender.id]
    if not targets:
        return
    # 비서별 push_enabled=False 사용자 제외
    targets = await filter_push_targets(session, sender, targets)
    if not targets:
        return
    tokens = [
        t
        for (t,) in await session.execute(
            select(Device.fcm_token).where(
                Device.user_id.in_(targets), Device.fcm_token.is_not(None)
            )
        )
    ]
    if tokens:
        task = asyncio.create_task(
            send_push(
                settings, tokens,
                title=sender.nickname, body=_preview_text(content)[:200],
                data={"type": "message.new"},
            )
        )
        _push_tasks.add(task)
        task.add_done_callback(_push_tasks.discard)


async def _bot_members(session: AsyncSession, member_ids: list[str]) -> list[User]:
    """member_ids 중 봇인 User 목록 반환."""
    return (
        await session.execute(
            select(User).where(User.id.in_(member_ids), User.is_bot.is_(True))
        )
    ).scalars().all()


async def _should_trigger_bot(
    session: AsyncSession, conv: Conversation, content: dict, member_ids: list[str], settings: Settings
) -> bool:
    if conv.type == "bot_dm":
        return True
    # 사람끼리 DM(봇 멤버 없음) — 트리거 안 함
    bots = await _bot_members(session, member_ids)
    if not bots:
        return False
    # 그룹/DM에 봇이 있을 때: 봇 이름 @멘션 또는 URL 포함 시에만
    text = content.get("text") or ""
    bot_nicks = {u.nickname for u in bots}
    mentioned = any(f"@{nick}" in text for nick in bot_nicks)
    return mentioned or bool(_URL_RE.search(text))


async def _pick_target_bot(
    session: AsyncSession, content: dict, member_ids: list[str]
) -> str | None:
    """멘션된 첫 봇의 user_id 반환. 멘션 없으면 None."""
    bots = await _bot_members(session, member_ids)
    if not bots:
        return None
    text = content.get("text") or ""
    for bot in bots:
        if f"@{bot.nickname}" in text:
            return bot.id
    # 멘션 없으면 첫 봇(교회 도우미는 1개)
    return bots[0].id if bots else None


async def _enqueue_bot_job(session: AsyncSession, redis, settings: Settings, msg: Message) -> None:
    member_ids = await get_member_ids(session, msg.conversation_id)
    target_bot_id = await _pick_target_bot(session, msg.content, member_ids)

    job = AiJob(
        user_id=msg.sender_id,
        conversation_id=msg.conversation_id,
        trigger_message_id=msg.id,
        kind="chat",
    )
    session.add(job)
    await session.commit()

    payload: dict = {
        "job_id": job.id,
        "conversation_id": msg.conversation_id,
        "message_id": msg.id,
        "user_id": msg.sender_id,
        "kind": "chat",
    }
    if target_bot_id:
        payload["target_bot_id"] = target_bot_id

    await redis.xadd(settings.ai_jobs_stream, payload)
