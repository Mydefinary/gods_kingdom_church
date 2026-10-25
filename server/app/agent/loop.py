"""LLM 봇 코어 — 세바스찬 에이전트 루프에서 도구·비서 라우팅·자가학습 메모리를 뺀 최소형.

흐름: quota 검사(anthropic만) → 대화 컨텍스트 구성(최근 메시지 + 롤링 요약 + 첨부 이미지)
→ messages.create 1회 → 텍스트 응답을 (실/의사)스트리밍으로 반환.

교회 AI 행정 도우미(FR-AI-*)의 RAG 검색·주보 초안 도구는 Phase 3에서
`app/modules/ai_admin`에 추가하고 이 루프에 도구 실행을 다시 붙인다(TODO).
"""
import asyncio
import base64
import datetime as dt
import logging
from dataclasses import dataclass, field
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.agent.guard import scrub_message
from app.agent.llm import request_extras, uses_prompt_cache
from app.agent.prompts import SYSTEM_PROMPT
from app.agent.quota import quota_exceeded, record_usage
from app.config import Settings
from app.models import (
    Attachment,
    Conversation,
    ConversationMember,
    Message,
    User,
    new_ulid,
)
from app.storage import get_storage
from app.ws.fanout import publish_to_users
from app.ws.protocol import envelope

logger = logging.getLogger(__name__)

CONTEXT_MESSAGES = 20
STREAM_CHUNK_CHARS = 48
MAX_ALBUM_IMAGES = 8

# 컨텍스트 주입 전 이미지 장변 상한(px). 초과 시 Pillow로 축소해 요청 페이로드 폭증 방지.
MAX_IMAGE_EDGE = 1568
IMAGE_JPEG_QUALITY = 85
RESPONSE_MAX_TOKENS = 2048

QUOTA_MESSAGE = "이번 달 AI 사용량을 모두 사용했어요. 다음 달에 다시 이용할 수 있어요."
FAILURE_MESSAGE = "죄송해요, 지금은 응답을 만들지 못했어요. 잠시 후 다시 시도해 주세요."


@dataclass
class AgentResult:
    content: dict[str, Any]  # 봇 메시지의 content (text)
    intro_text: str = ""  # 스트리밍으로 먼저 보여줄 텍스트
    llm_called: bool = field(default=True)


def _maybe_resize_image(data: bytes) -> tuple[bytes, str | None]:
    """장변이 MAX_IMAGE_EDGE를 넘으면 Pillow로 축소·JPEG 재인코딩. 실패하면 원본 그대로."""
    try:
        from io import BytesIO

        from PIL import Image

        with Image.open(BytesIO(data)) as img:
            longest = max(img.size)
            if longest <= MAX_IMAGE_EDGE:
                return data, None
            scale = MAX_IMAGE_EDGE / longest
            new_size = (max(1, round(img.width * scale)), max(1, round(img.height * scale)))
            resized = img.convert("RGB").resize(new_size, Image.LANCZOS)
            buf = BytesIO()
            resized.save(buf, format="JPEG", quality=IMAGE_JPEG_QUALITY)
            return buf.getvalue(), "image/jpeg"
    except Exception:
        logger.warning("이미지 리사이즈 실패 — 원본 사용", exc_info=True)
        return data, None


async def _load_image_block(
    session: AsyncSession,
    settings: Settings,
    attachment_id: str,
    *,
    user_id: str,
    conversation_id: str,
) -> dict[str, Any] | None:
    """첨부 이미지를 storage에서 읽어 Anthropic base64 image 블록으로 반환.

    ACL: 업로더가 요청 사용자 본인이거나 이 대화의 멤버인 경우에만 로드한다(아니면 스킵).
    """
    attachment = await session.get(Attachment, attachment_id)
    if attachment is None:
        return None
    if attachment.uploader_id != user_id:
        member = await session.get(
            ConversationMember, (conversation_id, attachment.uploader_id)
        )
        if member is None:
            logger.warning(
                "비전 첨부 ACL 거부 attachment_id=%s uploader=%s conv=%s",
                attachment_id, attachment.uploader_id, conversation_id,
            )
            return None
    try:
        data = await asyncio.to_thread(get_storage(settings).read, attachment.storage_path)
    except Exception:
        logger.warning("첨부 이미지 로드 실패 attachment_id=%s", attachment_id, exc_info=True)
        return None
    data, new_mime = await asyncio.to_thread(_maybe_resize_image, data)
    return {
        "type": "image",
        "source": {
            "type": "base64",
            "media_type": new_mime or attachment.mime or "image/jpeg",
            "data": base64.standard_b64encode(data).decode(),
        },
    }


async def _build_context(
    session: AsyncSession,
    settings: Settings,
    trigger: Message,
    user_id: str,
) -> list[dict[str, Any]]:
    """최근 대화 transcript + 롤링 요약 + 트리거 이미지로 user 턴 구성.

    동적 내용(날짜 등)은 system이 아닌 user 턴에 넣는다 — 시스템 프롬프트 캐시 prefix 불변.
    """
    rows = (
        await session.execute(
            select(Message, User)
            .join(User, User.id == Message.sender_id)
            .where(Message.conversation_id == trigger.conversation_id, Message.id <= trigger.id)
            .order_by(Message.id.desc())
            .limit(CONTEXT_MESSAGES)
        )
    ).all()
    rows.reverse()

    lines = []
    for msg, sender in rows:
        who = "도우미(나)" if sender.is_bot else sender.nickname
        text = msg.content.get("text") or f"[{msg.content.get('type')}]"
        # 메시지 텍스트는 비신뢰 입력 — 보이지 않는 문자·위조 구조 태그를 무력화.
        lines.append(f"{who}: {scrub_message(text)}")
    transcript = "\n".join(lines)

    blocks: list[dict[str, Any]] = []
    album_note = ""
    ctype = trigger.content.get("type")
    if ctype == "image" and trigger.content.get("attachment_id"):
        blk = await _load_image_block(
            session, settings, trigger.content["attachment_id"],
            user_id=user_id, conversation_id=trigger.conversation_id,
        )
        if blk is not None:
            blocks.append(blk)
    elif ctype == "album":
        ids = trigger.content.get("attachment_ids") or []
        for aid in ids[:MAX_ALBUM_IMAGES]:
            blk = await _load_image_block(
                session, settings, aid,
                user_id=user_id, conversation_id=trigger.conversation_id,
            )
            if blk is not None:
                blocks.append(blk)
        if len(ids) > MAX_ALBUM_IMAGES:
            album_note = f"(사진 {len(ids)}장 중 {MAX_ALBUM_IMAGES}장만 분석)\n\n"

    conv = await session.get(Conversation, trigger.conversation_id)
    summary_text = ""
    if conv is not None and conv.summary:
        summary_text = f"<이전 요약>\n{scrub_message(conv.summary)}\n</이전 요약>\n\n"

    today = dt.date.today().isoformat()
    blocks.append(
        {
            "type": "text",
            "text": (
                f"오늘 날짜: {today}\n\n"
                f"{summary_text}"
                f"{album_note}"
                "다음은 최근 대화 기록이야. 마지막 메시지에 응답해줘.\n"
                f"<대화>\n{transcript}\n</대화>"
            ),
        }
    )
    return [{"role": "user", "content": blocks}]


def build_cached_system(sys_text: str, *, provider: str) -> Any:
    """anthropic이면 cache_control이 달린 system 블록 리스트, 그 외는 평문 문자열."""
    if uses_prompt_cache(provider):
        return [{"type": "text", "text": sys_text, "cache_control": {"type": "ephemeral"}}]
    return sys_text


async def _create_message(client, stream_cb, **kwargs):
    """스트리밍 콜백이 있고 클라이언트가 지원하면 실스트리밍, 아니면 일반 호출.

    테스트의 FakeAnthropic은 create만 구현하므로 자동으로 비스트리밍 경로를 탄다.
    """
    kwargs.update(request_extras(client))
    if stream_cb is not None and hasattr(client.messages, "stream"):
        async with client.messages.stream(**kwargs) as stream:
            async for event in stream:
                if (
                    getattr(event, "type", "") == "content_block_delta"
                    and getattr(event.delta, "type", "") == "text_delta"
                ):
                    await stream_cb(event.delta.text)
            return await stream.get_final_message()
    return await client.messages.create(**kwargs)


async def run_agent(
    session: AsyncSession,
    settings: Settings,
    client,  # anthropic.AsyncAnthropic (테스트에서는 fake)
    *,
    job_id: str,
    user_id: str,
    trigger: Message,
    stream_cb=None,  # async (delta: str) -> None — 텍스트 델타 실시간 전달
    system_prompt: str | None = None,
    model: str | None = None,
    provider: str = "ollama",  # ollama | anthropic — 쿼터·캐시 정책에 사용
) -> AgentResult:
    model = model or settings.ollama_model
    messages = await _build_context(session, settings, trigger, user_id)
    system = build_cached_system(system_prompt or SYSTEM_PROMPT, provider=provider)

    # 쿼터는 유료 제공자(anthropic)에만 적용. 로컬 Ollama는 무료라 제한하지 않는다.
    if provider == "anthropic" and await quota_exceeded(session, settings, user_id):
        return AgentResult(content={"type": "text", "text": QUOTA_MESSAGE}, llm_called=False)

    response = await _create_message(
        client,
        stream_cb,
        model=model,
        max_tokens=RESPONSE_MAX_TOKENS,
        system=system,
        messages=messages,
    )
    usage = response.usage
    await record_usage(
        session,
        settings,
        user_id=user_id,
        job_id=job_id,
        model=model,
        input_tokens=getattr(usage, "input_tokens", 0) or 0,
        output_tokens=getattr(usage, "output_tokens", 0) or 0,
        cache_read_tokens=getattr(usage, "cache_read_input_tokens", 0) or 0,
    )
    text_parts = [b.text for b in response.content if getattr(b, "type", "") == "text"]
    text = "\n".join(text_parts).strip() or FAILURE_MESSAGE
    return AgentResult(content={"type": "text", "text": text}, intro_text=text)


async def stream_intro(
    redis, conversation_id: str, member_ids: list[str], intro_text: str
) -> str | None:
    """최종 텍스트를 청크로 나눠 의사 스트리밍(실스트리밍 미지원 클라이언트용). 반환: stream_id."""
    if not intro_text:
        return None
    stream_id = f"stm_{new_ulid()}"
    await publish_to_users(
        redis, member_ids,
        envelope("bot.stream_start", conversation_id,
                 {"conversation_id": conversation_id, "stream_id": stream_id}),
    )
    seq = 0
    for i in range(0, len(intro_text), STREAM_CHUNK_CHARS):
        seq += 1
        await publish_to_users(
            redis, member_ids,
            envelope("bot.stream_chunk", conversation_id,
                     {"stream_id": stream_id, "seq": seq,
                      "delta": intro_text[i : i + STREAM_CHUNK_CHARS]}),
        )
        await asyncio.sleep(0.02)
    return stream_id
