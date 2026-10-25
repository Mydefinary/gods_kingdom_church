"""대화 연속성 테스트 — 롤링 요약(maybe_update_summary)과 컨텍스트 주입."""
import uuid
from types import SimpleNamespace

import pytest


# ---------- Fake Anthropic (test_agent.py 패턴 재사용) ----------

def text_block(text):
    return SimpleNamespace(type="text", text=text)


def tool_use_block(name, tool_input, block_id="toolu_01"):
    return SimpleNamespace(type="tool_use", name=name, input=tool_input, id=block_id)


def fake_response(blocks, stop_reason="end_turn", input_tokens=10, output_tokens=5, cache_read=0):
    return SimpleNamespace(
        content=blocks,
        stop_reason=stop_reason,
        usage=SimpleNamespace(
            input_tokens=input_tokens,
            output_tokens=output_tokens,
            cache_read_input_tokens=cache_read,
        ),
    )


class FakeAnthropic:
    """messages.create 호출마다 미리 정의된 응답을 순서대로 반환."""

    def __init__(self, script):
        self.calls = []
        self.summary_response = None  # maybe_update_summary용 별도 응답 (있으면 우선)
        outer = self

        class _Messages:
            async def create(self, **kwargs):
                # summary 요청 감지: system이 문자열이면 요약 호출
                if isinstance(kwargs.get("system"), str) and outer.summary_response is not None:
                    return outer.summary_response
                outer.calls.append(kwargs)
                return script[len(outer.calls) - 1]

        self.messages = _Messages()


# ---------- 헬퍼 ----------

def _send(client, u, conv_id, text):
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=u["headers"],
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": text}},
    )
    assert r.status_code == 201, r.text
    return r.json()["message_id"]



# ---------- 롤링 요약 테스트 ----------

def test_maybe_update_summary_updates_when_enough_messages(client, make_user):
    """메시지 SUMMARY_BATCH개 이상 쌓이면 maybe_update_summary가 True 반환 + summary 갱신."""
    from app.agent.summary import KEEP_RECENT, SUMMARY_BATCH
    u = make_user()
    conv_id = u["bot_conversation_id"]
    user_id = u["user"]["id"]

    # 충분한 메시지 생성 (SUMMARY_BATCH + KEEP_RECENT + 1개)
    total = SUMMARY_BATCH + KEEP_RECENT + 1

    async def _create_messages():
        from app.db import SessionLocal
        from app.models import Conversation, Message, User, new_ulid, utcnow
        from sqlalchemy import select

        async with SessionLocal() as session:
            # 봇 유저 찾기
            bot_user = (
                await session.execute(
                    select(User).where(User.is_bot.is_(True)).limit(1)
                )
            ).scalars().first()

            for i in range(total):
                sender_id = user_id if i % 2 == 0 else bot_user.id
                msg = Message(
                    id=new_ulid(),
                    conversation_id=conv_id,
                    sender_id=sender_id,
                    content={"type": "text", "text": f"메시지 {i+1}번입니다."},
                )
                session.add(msg)
            await session.commit()

    client.portal.call(_create_messages)

    # FakeAnthropic으로 요약 응답 시뮬레이션
    async def _run_summary():
        from app.agent.summary import maybe_update_summary
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import Conversation

        fake_client = FakeAnthropic([])
        fake_client.summary_response = fake_response([text_block("테스트 요약본: 대화가 진행됐음.")])

        async with SessionLocal() as session:
            settings = get_settings()
            result = await maybe_update_summary(
                session, settings, fake_client, "claude-test-model", conv_id
            )
            conv = await session.get(Conversation, conv_id)
            return result, conv.summary, conv.summary_through_id

    result, summary, through_id = client.portal.call(_run_summary)
    assert result is True
    assert summary is not None
    assert "요약" in summary
    assert through_id is not None


def test_maybe_update_summary_false_when_too_few(client, make_user):
    """메시지가 SUMMARY_BATCH 미만이면 False 반환."""
    from app.agent.summary import SUMMARY_BATCH
    u = make_user()
    conv_id = u["bot_conversation_id"]

    async def _run():
        from app.agent.summary import maybe_update_summary
        from app.config import get_settings
        from app.db import SessionLocal

        fake_client = FakeAnthropic([])
        fake_client.summary_response = fake_response([text_block("요약")])

        async with SessionLocal() as session:
            settings = get_settings()
            return await maybe_update_summary(
                session, settings, fake_client, "claude-test-model", conv_id
            )

    result = client.portal.call(_run)
    assert result is False


def test_maybe_update_summary_false_when_client_none(client, make_user):
    """client=None이면 즉시 False."""
    u = make_user()
    conv_id = u["bot_conversation_id"]

    async def _run():
        from app.agent.summary import maybe_update_summary
        from app.config import get_settings
        from app.db import SessionLocal

        async with SessionLocal() as session:
            return await maybe_update_summary(
                session, get_settings(), None, "any-model", conv_id
            )

    assert client.portal.call(_run) is False


# ---------- _build_context가 summary를 포함하는지 ----------

def test_build_context_includes_summary(client, make_user):
    """_build_context가 conv.summary를 user 턴에 삽입하는지."""
    u = make_user()
    conv_id = u["bot_conversation_id"]
    user_id = u["user"]["id"]

    # 메시지 하나 생성
    msg_id = _send(client, u, conv_id, "안녕!")

    async def _setup_and_build():
        from app.agent.loop import _build_context
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import Conversation, Message

        async with SessionLocal() as session:
            # summary 설정
            conv = await session.get(Conversation, conv_id)
            conv.summary = "이전에 프로젝트 A에 대해 논의했음."
            await session.commit()

            trigger = await session.get(Message, msg_id)
            messages = await _build_context(session, get_settings(), trigger, user_id)

        return messages

    messages = client.portal.call(_setup_and_build)
    assert len(messages) == 1
    assert messages[0]["role"] == "user"
    user_text = ""
    for block in messages[0]["content"]:
        if isinstance(block, dict) and block.get("type") == "text":
            user_text += block["text"]
    assert "이전에 프로젝트 A에 대해 논의했음" in user_text


# ---------- 회귀: 기존 run_agent 흐름이 깨지지 않는지 ----------

def test_regression_run_agent_still_works(client, make_user):
    """_build_context에 Conversation 조회가 추가됐지만 기존 에이전트 루프가 정상 동작."""
    u = make_user()
    msg_id = _send(client, u, u["bot_conversation_id"], "테스트 메시지")

    fake = FakeAnthropic([
        fake_response([text_block("정상 응답입니다.")]),
    ])

    async def _go():
        from app.agent.loop import run_agent
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import Message

        async with SessionLocal() as session:
            trigger = await session.get(Message, msg_id)
            return await run_agent(
                session, get_settings(), fake,
                job_id=None, user_id=u["user"]["id"], trigger=trigger,
            )

    res = client.portal.call(_go)
    assert res.content["type"] == "text"
    assert "정상 응답" in res.content["text"]
