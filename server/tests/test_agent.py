"""LLM 봇 코어(run_agent) 테스트 — Anthropic 호환 클라이언트는 모킹 (키·Ollama 불필요)."""
import uuid
from types import SimpleNamespace


# ---------- Fake Anthropic ----------

def text_block(text):
    return SimpleNamespace(type="text", text=text)


def fake_response(blocks, stop_reason="end_turn", input_tokens=100, output_tokens=50, cache_read=0):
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
        outer = self

        class _Messages:
            async def create(self, **kwargs):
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


def _make_runner(fake, u, message_id, provider="ollama", model="gemma-test"):
    async def _go():
        from app.agent.loop import run_agent
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import Message

        async with SessionLocal() as session:
            trigger = await session.get(Message, message_id)
            return await run_agent(
                session, get_settings(), fake,
                job_id=None, user_id=u["user"]["id"], trigger=trigger,
                provider=provider, model=model,
            )

    return _go


def _fetch_usage(user_id):
    async def _go():
        from sqlalchemy import select

        from app.agent.quota import current_period
        from app.db import SessionLocal
        from app.models import LlmUsage, UserQuota

        async with SessionLocal() as session:
            rows = (
                await session.execute(select(LlmUsage).where(LlmUsage.user_id == user_id))
            ).scalars().all()
            quota = await session.get(UserQuota, (user_id, current_period()))
            return rows, quota

    return _go


def _exhaust_quota(user_id):
    async def _go():
        from app.agent.quota import get_or_create_quota
        from app.config import get_settings
        from app.db import SessionLocal

        async with SessionLocal() as session:
            quota = await get_or_create_quota(session, get_settings(), user_id)
            quota.tokens_used = quota.token_limit
            await session.commit()

    return _go


# ---------- 테스트 ----------

def test_plain_text_answer_ollama(client, make_user):
    u = make_user()
    msg_id = _send(client, u, u["bot_conversation_id"], "안녕!")
    fake = FakeAnthropic([fake_response([text_block("안녕하세요! 무엇을 도와드릴까요?")])])
    res = client.portal.call(_make_runner(fake, u, msg_id))
    assert res.content == {"type": "text", "text": "안녕하세요! 무엇을 도와드릴까요?"}
    # ollama 경로는 cache_control 없이 system을 문자열로 전달, 도구 없음
    assert isinstance(fake.calls[0]["system"], str)
    assert "tools" not in fake.calls[0]
    # 대화 기록이 user 턴에 들어감
    text_blocks = [b for b in fake.calls[0]["messages"][0]["content"] if b["type"] == "text"]
    assert "안녕!" in text_blocks[-1]["text"]


def test_anthropic_records_usage_and_caches_system(client, make_user):
    u = make_user()
    msg_id = _send(client, u, u["bot_conversation_id"], "주일 예배 시간 알려줘")
    fake = FakeAnthropic([fake_response([text_block("주일 오전 11시예요.")],
                                        input_tokens=200, output_tokens=80, cache_read=150)])
    res = client.portal.call(_make_runner(fake, u, msg_id, provider="anthropic", model="claude-test"))
    assert res.content["text"] == "주일 오전 11시예요."
    usage_rows, quota = client.portal.call(_fetch_usage(u["user"]["id"]))
    assert len(usage_rows) == 1
    assert usage_rows[0].cache_read_tokens == 150
    assert quota.tokens_used == 200 + 80
    system = fake.calls[0]["system"]
    assert system[0]["cache_control"] == {"type": "ephemeral"}


def test_quota_exceeded_skips_anthropic(client, make_user):
    u = make_user()
    msg_id = _send(client, u, u["bot_conversation_id"], "요약해줘")
    client.portal.call(_exhaust_quota(u["user"]["id"]))
    fake = FakeAnthropic([])  # 호출되면 IndexError
    res = client.portal.call(_make_runner(fake, u, msg_id, provider="anthropic"))
    assert res.llm_called is False
    assert "사용량" in res.content["text"]
    assert fake.calls == []


def test_ollama_ignores_quota(client, make_user):
    u = make_user()
    msg_id = _send(client, u, u["bot_conversation_id"], "안녕")
    client.portal.call(_exhaust_quota(u["user"]["id"]))
    fake = FakeAnthropic([fake_response([text_block("로컬 응답")])])
    res = client.portal.call(_make_runner(fake, u, msg_id, provider="ollama"))
    assert res.llm_called is True
    assert res.content["text"] == "로컬 응답"


def test_empty_answer_falls_back_to_failure_message(client, make_user):
    from app.agent.loop import FAILURE_MESSAGE

    u = make_user()
    msg_id = _send(client, u, u["bot_conversation_id"], "?")
    fake = FakeAnthropic([fake_response([])])
    res = client.portal.call(_make_runner(fake, u, msg_id))
    assert res.content["text"] == FAILURE_MESSAGE


def test_quota_endpoint(client, make_user):
    u = make_user()
    r = client.get("/api/v1/me/quota", headers=u["headers"])
    assert r.status_code == 200
    body = r.json()
    assert body["tokens_used"] == 0
    assert body["remaining"] == body["token_limit"]


def test_attachment_upload_and_acl(client, make_user):
    u, stranger = make_user(), make_user()
    r = client.post(
        "/api/v1/attachments", headers=u["headers"],
        files={"file": ("photo.png", b"\x89PNG\r\n\x1a\nfake image bytes", "image/png")},
    )
    assert r.status_code == 201, r.text
    att_id = r.json()["attachment_id"]

    r = client.get(f"/api/v1/attachments/{att_id}", headers=u["headers"])
    assert r.status_code == 200

    r = client.get(f"/api/v1/attachments/{att_id}", headers=stranger["headers"])
    assert r.status_code == 403
