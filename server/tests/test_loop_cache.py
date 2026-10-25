"""build_cached_system — 제공자별 system 프롬프트 cache_control 적용/미적용."""
from app.agent.loop import build_cached_system


def test_anthropic_caches_system():
    system = build_cached_system("SYS", provider="anthropic")
    assert isinstance(system, list)
    assert system[-1]["text"] == "SYS"
    assert system[-1]["cache_control"] == {"type": "ephemeral"}


def test_ollama_plain_system():
    assert build_cached_system("SYS", provider="ollama") == "SYS"
