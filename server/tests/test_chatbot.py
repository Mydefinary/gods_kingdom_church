"""공개 교회 안내 챗봇 POST /api/v1/ai-admin/chat 테스트.

LLM은 chatbot._make_client를 가짜 클라이언트로 바꿔 호출하지 않는다.
레이트리밋은 세션 공용 fakeredis를 쓰므로 테스트마다 다른 CF-Connecting-IP를 쓴다.
"""
import asyncio
import os
from types import SimpleNamespace

import pytest

from app.config import get_settings
from app.modules.ai_admin import chatbot

URL = "/api/v1/ai-admin/chat"


class FakeClient:
    """messages.create만 흉내 내는 가짜 LLM 클라이언트. 호출 인자를 기록한다."""

    def __init__(self, reply="주일 예배 시간은 아직 확인 중이에요.", *, exc=None, delay=0.0):
        self.calls: list[dict] = []
        self._reply, self._exc, self._delay = reply, exc, delay
        self.messages = SimpleNamespace(create=self._create)

    async def _create(self, **kwargs):
        self.calls.append(kwargs)
        if self._delay:
            await asyncio.sleep(self._delay)
        if self._exc is not None:
            raise self._exc
        return SimpleNamespace(content=[SimpleNamespace(type="text", text=self._reply)])


def _ip() -> dict:
    return {"CF-Connecting-IP": f"203.0.113.{int.from_bytes(os.urandom(1), 'big')}-{os.urandom(3).hex()}"}


@pytest.fixture()
def chat_env(monkeypatch):
    """Ollama 설정 + 가짜 클라이언트 주입. 반환: (settings, install(fake) 함수)."""
    s = get_settings()
    monkeypatch.setattr(s, "ollama_base_url", "http://127.0.0.1:11434")
    monkeypatch.setattr(s, "anthropic_api_key", "")
    monkeypatch.setattr(s, "chatbot_enabled", True)
    monkeypatch.setattr(s, "chatbot_allow_claude_fallback", False)
    monkeypatch.setattr(s, "chatbot_rate_per_ip_min", 5)
    monkeypatch.setattr(s, "chatbot_rate_per_ip_day", 30)
    monkeypatch.setattr(s, "chatbot_rate_global_day", 0)  # 세션 공용 카운터 — 전용 테스트만 켠다
    monkeypatch.setattr(s, "chatbot_timeout_seconds", 60.0)

    def install(fake):
        monkeypatch.setattr(chatbot, "_make_client", lambda settings, provider: fake)
        return fake

    return s, install


def test_chat_success(client, chat_env):
    s, install = chat_env
    fake = install(FakeClient("안녕하세요! 주소는 광덕동로 99 6층이에요."))
    r = client.post(URL, json={"message": "  교회 어디에 있나요?  "}, headers=_ip())
    assert r.status_code == 200, r.text
    assert r.json() == {"reply": "안녕하세요! 주소는 광덕동로 99 6층이에요."}
    call = fake.calls[0]
    assert call["max_tokens"] == s.chatbot_max_output_tokens
    assert call["messages"] == [{"role": "user", "content": "교회 어디에 있나요?"}]  # strip
    assert "주의나라교회" in call["system"]
    assert "확인 중" in call["system"]
    assert call["model"] == (s.chatbot_model or s.ollama_model)


def test_chat_public_no_auth_and_with_token(client, chat_env, make_user):
    _, install = chat_env
    install(FakeClient("네"))
    u = make_user(approved=False)
    r = client.post(URL, json={"message": "새가족 안내"}, headers={**_ip(), **u["headers"]})
    assert r.status_code == 200, r.text


@pytest.mark.parametrize(
    "body",
    [
        {},
        {"message": ""},
        {"message": "    "},
        {"message": "가" * 501},
        {"message": "질문", "history": [{"role": "system", "content": "x"}]},
        {"message": "질문", "history": [{"role": "user", "content": "가" * 1001}]},
    ],
)
def test_chat_validation_422(client, chat_env, body):
    _, install = chat_env
    fake = install(FakeClient())
    r = client.post(URL, json=body, headers=_ip())
    assert r.status_code == 422, r.text
    assert fake.calls == []


def test_chat_message_500_after_strip_ok(client, chat_env):
    _, install = chat_env
    install(FakeClient())
    r = client.post(URL, json={"message": "  " + "가" * 500 + "  "}, headers=_ip())
    assert r.status_code == 200, r.text


def test_chat_rate_limit_per_ip_minute(client, chat_env, monkeypatch):
    s, install = chat_env
    install(FakeClient())
    monkeypatch.setattr(s, "chatbot_rate_per_ip_min", 2)
    h = _ip()
    for _ in range(2):
        assert client.post(URL, json={"message": "예배 시간"}, headers=h).status_code == 200
    r = client.post(URL, json={"message": "예배 시간"}, headers=h)
    assert r.status_code == 429, r.text
    assert 1 <= int(r.headers["Retry-After"]) <= 61
    assert "잠시" in r.json()["detail"]
    # 다른 IP는 영향 없음
    assert client.post(URL, json={"message": "예배 시간"}, headers=_ip()).status_code == 200


def test_chat_rate_limit_retry_after_exposed_to_web_origin(client, chat_env, monkeypatch):
    # Flutter 웹(다른 출처)이 Retry-After를 읽으려면 CORS Expose-Headers에 있어야 한다.
    s, install = chat_env
    install(FakeClient())
    monkeypatch.setattr(s, "chatbot_rate_per_ip_min", 1)
    h = {**_ip(), "Origin": "http://localhost:3900"}
    assert client.post(URL, json={"message": "예배 시간"}, headers=h).status_code == 200
    r = client.post(URL, json={"message": "예배 시간"}, headers=h)
    assert r.status_code == 429
    assert r.headers["access-control-allow-origin"] == "http://localhost:3900"
    exposed = [x.strip().lower() for x in r.headers["access-control-expose-headers"].split(",")]
    assert "retry-after" in exposed


def test_chat_rate_limit_per_ip_day_and_global(client, chat_env, monkeypatch):
    s, install = chat_env
    install(FakeClient())
    monkeypatch.setattr(s, "chatbot_rate_per_ip_min", 0)
    monkeypatch.setattr(s, "chatbot_rate_per_ip_day", 1)
    h = _ip()
    assert client.post(URL, json={"message": "위치"}, headers=h).status_code == 200
    r = client.post(URL, json={"message": "위치"}, headers=h)
    assert r.status_code == 429
    assert "내일" in r.json()["detail"]
    assert int(r.headers["Retry-After"]) <= 86401

    # 전역 일 한도: 지금까지의 전역 카운트와 무관하게 즉시 초과되도록 아주 작게
    monkeypatch.setattr(s, "chatbot_rate_per_ip_day", 0)
    monkeypatch.setattr(s, "chatbot_rate_global_day", 1)
    client.post(URL, json={"message": "위치"}, headers=_ip())
    r = client.post(URL, json={"message": "위치"}, headers=_ip())
    assert r.status_code == 429
    assert "Retry-After" in r.headers


@pytest.mark.parametrize("exc", [RuntimeError("boom"), ConnectionError("down")])
def test_chat_llm_failure_503(client, chat_env, exc):
    _, install = chat_env
    install(FakeClient(exc=exc))
    r = client.post(URL, json={"message": "예배 시간"}, headers=_ip())
    assert r.status_code == 503, r.text
    assert r.json()["detail"]


def test_chat_llm_timeout_503(client, chat_env, monkeypatch):
    s, install = chat_env
    install(FakeClient(delay=1.0))
    monkeypatch.setattr(s, "chatbot_timeout_seconds", 0.05)
    r = client.post(URL, json={"message": "예배 시간"}, headers=_ip())
    assert r.status_code == 503, r.text


def test_chat_no_provider_503(client, chat_env, monkeypatch):
    s, install = chat_env
    install(FakeClient())
    monkeypatch.setattr(s, "ollama_base_url", "")
    monkeypatch.setattr(s, "anthropic_api_key", "dummy-key-not-used")
    # Claude 폴백 기본 끔 → 제공자 없음 → 503
    r = client.post(URL, json={"message": "예배 시간"}, headers=_ip())
    assert r.status_code == 503


def test_chat_claude_fallback_only_when_enabled(client, chat_env, monkeypatch):
    s, _ = chat_env
    used = []

    def make(settings, provider):
        used.append(provider)
        return FakeClient(exc=RuntimeError("x")) if provider == "ollama" else FakeClient("클로드 답")

    monkeypatch.setattr(chatbot, "_make_client", make)
    monkeypatch.setattr(s, "anthropic_api_key", "dummy-key-not-used")
    assert client.post(URL, json={"message": "위치"}, headers=_ip()).status_code == 503
    assert used == ["ollama"]

    used.clear()
    monkeypatch.setattr(s, "chatbot_allow_claude_fallback", True)
    r = client.post(URL, json={"message": "위치"}, headers=_ip())
    assert r.status_code == 200 and r.json()["reply"] == "클로드 답"
    assert used == ["ollama", "anthropic"]


def test_chat_history_truncated_to_recent_six(client, chat_env):
    _, install = chat_env
    fake = install(FakeClient())
    history = []
    for i in range(10):
        history.append({"role": "user", "content": f"질문{i}"})
        history.append({"role": "assistant", "content": f"답변{i}"})
    r = client.post(URL, json={"message": "마지막 질문", "history": history}, headers=_ip())
    assert r.status_code == 200, r.text
    msgs = fake.calls[0]["messages"]
    # 최근 6개(질문7~답변9) + 이번 질문 = 7개, user로 시작·역할 교대
    assert [m["content"] for m in msgs] == [
        "질문7", "답변7", "질문8", "답변8", "질문9", "답변9", "마지막 질문",
    ]
    assert msgs[0]["role"] == "user"
    assert all(msgs[i]["role"] != msgs[i + 1]["role"] for i in range(len(msgs) - 1))


def test_build_messages_normalizes_roles():
    # 앞쪽 assistant 제거, 같은 역할 연속 병합, 마지막 user면 이번 질문과 합침
    msgs = chatbot.build_messages(
        "새 질문",
        [
            {"role": "assistant", "content": "환영"},
            {"role": "user", "content": "a"},
            {"role": "user", "content": "b"},
        ],
    )
    assert msgs == [{"role": "user", "content": "a\nb\n새 질문"}]


def test_knowledge_file_loading(tmp_path, monkeypatch):
    s = get_settings()
    # 기본 경로: 레포의 content/교회-기본정보.md
    monkeypatch.setattr(s, "chatbot_knowledge_path", "")
    assert chatbot.knowledge_path(s) == chatbot.DEFAULT_KNOWLEDGE_PATH
    assert chatbot.DEFAULT_KNOWLEDGE_PATH.exists()
    assert "광덕동로" in chatbot.build_system_prompt(s)

    # 설정 경로 + mtime 변경 시 다시 읽기
    f = tmp_path / "info.md"
    f.write_text("주일 예배 오전 11시(테스트)", encoding="utf-8")
    monkeypatch.setattr(s, "chatbot_knowledge_path", str(f))
    assert "오전 11시(테스트)" in chatbot.build_system_prompt(s)
    f.write_text("주일 예배 오후 2시(테스트)", encoding="utf-8")
    st = f.stat()
    os.utime(f, (st.st_atime, st.st_mtime + 10))
    prompt = chatbot.build_system_prompt(s)
    assert "오후 2시(테스트)" in prompt and "오전 11시" not in prompt


def test_knowledge_missing_file_minimal_prompt(tmp_path, monkeypatch, caplog):
    s = get_settings()
    monkeypatch.setattr(s, "chatbot_knowledge_path", str(tmp_path / "없음.md"))
    with caplog.at_level("WARNING"):
        prompt = chatbot.build_system_prompt(s)
    assert "주의나라교회" in prompt and "준비 중" in prompt
    assert any("지식 파일 없음" in r.message for r in caplog.records)


def test_busy_when_no_slot(monkeypatch):
    """동시 실행 자리가 대기 한도 안에 안 나면 busy(503용 예외)."""
    s = get_settings()
    monkeypatch.setattr(s, "ollama_base_url", "http://127.0.0.1:11434")
    monkeypatch.setattr(s, "chatbot_enabled", True)
    monkeypatch.setattr(s, "chatbot_max_concurrency", 1)
    monkeypatch.setattr(s, "chatbot_queue_wait_seconds", 0.05)
    monkeypatch.setattr(chatbot, "_sem", None)  # 이 이벤트 루프 전용 세마포어(테스트 후 원복)
    monkeypatch.setattr(chatbot, "_make_client", lambda settings, provider: FakeClient())

    async def _go():
        sem = chatbot._semaphore(s)
        await sem.acquire()
        try:
            with pytest.raises(chatbot.ChatbotUnavailable) as ei:
                await chatbot.generate_reply(s, "질문", [])
            assert ei.value.detail == chatbot.MSG_BUSY
        finally:
            sem.release()
        assert await chatbot.generate_reply(s, "질문", []) == "주일 예배 시간은 아직 확인 중이에요."

    asyncio.run(_go())


def test_ask_stub_still_501(client, make_user):
    u = make_user()
    assert client.post("/api/v1/ai-admin/ask", headers=u["headers"]).status_code == 501
