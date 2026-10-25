"""롤링 요약 — 긴 대화에서도 컨텍스트가 안 깨지도록 오래된 메시지를 점진적으로 요약.

maybe_update_summary를 봇 응답 후 호출하면, 요약 미적용 메시지가 SUMMARY_BATCH개 이상
쌓였을 때 light_model로 누적 요약을 갱신한다. 본 응답 흐름을 방해하지 않도록 예외는 잡아서
False만 반환한다.
"""
import logging

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.agent.llm import request_extras
from app.config import Settings
from app.models import Conversation, Message, User

logger = logging.getLogger(__name__)

KEEP_RECENT = 10       # 요약 대상에서 제외할 최근 메시지 수
SUMMARY_BATCH = 20     # 이 수 이상 쌓여야 요약 실행
SUMMARY_MAX_CHARS = 1500  # 요약문 최대 길이


async def maybe_update_summary(
    session: AsyncSession,
    settings: Settings,
    client,           # anthropic.AsyncAnthropic (None이면 즉시 False)
    light_model: str,
    conversation_id: str,
) -> bool:
    """필요하면 Conversation.summary를 갱신하고 True 반환, 아니면 False.

    - 아직 요약 안 된 메시지(id > summary_through_id) 중 최근 KEEP_RECENT개를 제외한 것을 후보로.
    - 후보가 SUMMARY_BATCH 미만이면 아무것도 안 하고 False.
    - 예외는 잡아서 False (로그만) — 본 응답 흐름 방해 금지.
    """
    if client is None:
        return False

    try:
        conv = await session.get(Conversation, conversation_id)
        if conv is None:
            return False

        # 아직 요약 안 된 메시지 조회 (id 오름차순)
        q = (
            select(Message, User)
            .join(User, User.id == Message.sender_id)
            .where(Message.conversation_id == conversation_id)
        )
        if conv.summary_through_id:
            q = q.where(Message.id > conv.summary_through_id)
        q = q.order_by(Message.id.asc())

        rows = (await session.execute(q)).all()

        # 최근 KEEP_RECENT개 제외
        candidates = rows[: max(0, len(rows) - KEEP_RECENT)]

        if len(candidates) < SUMMARY_BATCH:
            return False

        # transcript 작성
        lines = []
        for msg, sender in candidates:
            who = "비서(나)" if sender.is_bot else sender.nickname
            text = msg.content.get("text") or f"[{msg.content.get('type')}]"
            lines.append(f"{who}: {text}")
        transcript = "\n".join(lines)

        last_msg_id = candidates[-1][0].id

        # LLM으로 누적 요약 생성
        response = await client.messages.create(
            model=light_model,
            max_tokens=700,
            system=(
                f"다음 대화의 핵심(결정·사실·진행상황·할일)을 한국어로 간결히 누적 요약. "
                f"기존 요약을 갱신해 한 덩어리로. 최대 {SUMMARY_MAX_CHARS}자."
            ),
            messages=[
                {
                    "role": "user",
                    "content": (
                        f"기존 요약:\n{conv.summary or '(없음)'}\n\n"
                        f"새 대화:\n{transcript}"
                    ),
                }
            ],
            **request_extras(client),  # gemma면 thinking 비활성
        )

        new_summary = ""
        if response.content:
            block = response.content[0]
            new_summary = getattr(block, "text", "") or ""
        new_summary = new_summary.strip()[:SUMMARY_MAX_CHARS]

        conv.summary = new_summary
        conv.summary_through_id = last_msg_id
        await session.commit()
        logger.info("summary updated for conv %s (through %s)", conversation_id, last_msg_id)
        return True

    except Exception:
        logger.warning("maybe_update_summary failed for conv %s", conversation_id, exc_info=True)
        return False
