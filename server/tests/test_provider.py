"""LLM 제공자 추상화(Ollama 기본 + Anthropic 폴백) — 설정·선택·강제·전환 명령."""
from tests.test_agent import _send

DUMMY_KEY = "test-anthropic-key"


def _settings(monkeypatch, *, ollama=True, anthropic=True, force="", default="ollama"):
    from app.config import get_settings

    s = get_settings()
    monkeypatch.setattr(s, "ollama_base_url", "http://127.0.0.1:11434" if ollama else "")
    monkeypatch.setattr(s, "anthropic_api_key", DUMMY_KEY if anthropic else "")
    monkeypatch.setattr(s, "llm_force_provider", force)
    monkeypatch.setattr(s, "llm_default_provider", default)
    return s


# ---------- 순수 단위 ----------

def test_parse_provider_command():
    from app.worker.main import parse_provider_command

    assert parse_provider_command("@ollama") == "ollama"
    assert parse_provider_command("@gemma") == "ollama"
    assert parse_provider_command(" @Claude ") == "anthropic"
    assert parse_provider_command("/claude") == "anthropic"
    assert parse_provider_command("안녕 클로드") is None
    assert parse_provider_command(None) is None


def test_normalize_provider_aliases():
    from app.agent.llm import normalize_provider

    assert normalize_provider("gemma") == "ollama"
    assert normalize_provider("Claude") == "anthropic"
    assert normalize_provider("anthropic") == "anthropic"
    assert normalize_provider("glm") is None
    assert normalize_provider("") is None


def test_provider_config_and_model(monkeypatch):
    from app.agent import llm

    s = _settings(monkeypatch)
    monkeypatch.setattr(s, "ollama_model", "gemma4:12b")
    monkeypatch.setattr(s, "anthropic_model", "claude-opus-5-5")
    assert llm.provider_configured(s, "ollama") is True
    assert llm.provider_configured(s, "anthropic") is True
    assert llm.model_for(s, "ollama") == "gemma4:12b"
    assert llm.model_for(s, "anthropic") == "claude-opus-5-5"
    assert set(llm.build_clients(s).keys()) == {"ollama", "anthropic"}

    s = _settings(monkeypatch, ollama=False)
    assert set(llm.build_clients(s).keys()) == {"anthropic"}


def test_default_is_ollama_with_anthropic_fallback(monkeypatch):
    from app.agent import llm

    s = _settings(monkeypatch)
    clients = {"ollama": object(), "anthropic": object()}
    assert llm.resolve_provider(s, clients)[0] == "ollama"
    # 로컬 미설정(장애) → anthropic 폴백
    assert llm.resolve_provider(s, {"anthropic": clients["anthropic"]})[0] == "anthropic"
    assert llm.resolve_provider(s, {}) == (None, None)


def test_conversation_override_and_force(monkeypatch):
    from types import SimpleNamespace

    from app.agent import llm

    clients = {"ollama": object(), "anthropic": object()}
    s = _settings(monkeypatch)
    conv = SimpleNamespace(bot_provider="anthropic")
    assert llm.resolve_provider(s, clients, conv=conv)[0] == "anthropic"
    # 강제 설정은 대화별 선택보다 우선, 클라이언트 없으면 (None, None)
    s = _settings(monkeypatch, force="ollama")
    assert llm.resolve_provider(s, clients, conv=conv)[0] == "ollama"
    assert llm.resolve_provider(s, {"anthropic": clients["anthropic"]}) == (None, None)
    assert llm.provider_configured(s, "anthropic") is False


def test_ollama_client_disables_thinking_and_long_timeout(monkeypatch):
    from app.agent import llm

    s = _settings(monkeypatch)
    c = llm.make_client(s, "ollama")
    assert llm.request_extras(c) == {"thinking": {"type": "disabled"}}
    assert llm.timeout_for(s, "ollama") >= 300
    assert llm.request_extras(llm.make_client(s, "anthropic")) == {}


# ---------- 전환 명령 (워커 handle_job) ----------

def _handle(u, conv_id, msg_id, clients, settings):
    async def _go():
        import fakeredis.aioredis

        from app.db import SessionLocal
        from app.models import AiJob, Conversation
        from app.worker.main import handle_job

        r = fakeredis.aioredis.FakeRedis(decode_responses=True)
        async with SessionLocal() as session:
            job = AiJob(user_id=u["user"]["id"], conversation_id=conv_id, trigger_message_id=msg_id)
            session.add(job)
            await session.commit()
            fields = {"job_id": job.id, "conversation_id": conv_id,
                      "message_id": msg_id, "user_id": u["user"]["id"]}
            await handle_job(session, r, settings, fields, clients)
            conv = await session.get(Conversation, conv_id)
            return conv.bot_provider

    return _go


def test_switch_to_configured_claude(client, make_user, monkeypatch):
    s = _settings(monkeypatch)
    u = make_user()
    conv = u["bot_conversation_id"]
    msg_id = _send(client, u, conv, "@claude")
    assert client.portal.call(_handle(u, conv, msg_id, {}, s)) == "anthropic"


def test_switch_to_unconfigured_provider_keeps_default(client, make_user, monkeypatch):
    s = _settings(monkeypatch, anthropic=False)
    u = make_user()
    conv = u["bot_conversation_id"]
    msg_id = _send(client, u, conv, "@claude")
    assert client.portal.call(_handle(u, conv, msg_id, {}, s)) is None
