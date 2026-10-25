"""LLM 제공자 추상화 — Ollama(로컬 Gemma, 기본) + Anthropic(Claude API, 폴백).

두 제공자 모두 Anthropic SDK(AsyncAnthropic)로 호출한다:
- ollama   : Ollama가 네이티브로 제공하는 Anthropic 호환 /v1/messages로 base_url 직결
             (예: http://127.0.0.1:11434). 비용 0, 교인 정보가 외부로 나가지 않는다.
- anthropic: 공식 Claude API(Messages API). 복잡 작업·문서 생성·로컬 장애 시 폴백.

선택 순서(resolve_provider): 강제 설정 → 대화별 명시 전환 → 기본 제공자 → 설정된 아무 제공자.
세바스찬의 요금제 기반 라우팅·GLM 제공자는 제거했다(과금 모델 없음).
"""
import httpx
from anthropic import AsyncAnthropic

from app.config import Settings

PROVIDERS = ("ollama", "anthropic")

# 클라우드 호출 타임아웃(초). 로컬(ollama)은 최소 300초(12B 로컬 추론은 느림).
LLM_TIMEOUT_SECONDS = 120.0
LOCAL_LLM_MIN_TIMEOUT_SECONDS = 300.0

# Ollama는 인증이 없지만 SDK가 api_key를 요구한다 — 의미 없는 더미 값.
_OLLAMA_DUMMY_KEY = "ollama-local-no-auth"


def timeout_for(settings: Settings, provider: str) -> float:
    """제공자별 요청 타임아웃(초). ollama는 최소 300초, 그 외는 120초."""
    if provider == "ollama":
        configured = float(getattr(settings, "ollama_timeout_seconds", 0) or 0)
        return max(LOCAL_LLM_MIN_TIMEOUT_SECONDS, configured)
    return LLM_TIMEOUT_SECONDS


def _http_client(
    settings: Settings, timeout: float = LLM_TIMEOUT_SECONDS
) -> httpx.AsyncClient | None:
    """TLS 검증을 끈 httpx 클라이언트(llm_verify_tls=False일 때만). 기본은 None(SDK 기본)."""
    if settings.llm_verify_tls:
        return None
    return httpx.AsyncClient(verify=False, timeout=httpx.Timeout(timeout, connect=10.0))


def normalize_provider(name: str | None) -> str | None:
    """제공자 이름 정규화. 별칭(gemma→ollama, claude→anthropic) 허용, 알 수 없으면 None."""
    n = (name or "").strip().lower()
    alias = {"gemma": "ollama", "claude": "anthropic"}
    n = alias.get(n, n)
    return n if n in PROVIDERS else None


def forced_provider(settings: Settings) -> str | None:
    """llm_force_provider가 유효값이면 그 이름, 아니면 None."""
    return normalize_provider(getattr(settings, "llm_force_provider", ""))


def default_provider(settings: Settings) -> str:
    return normalize_provider(settings.llm_default_provider) or "ollama"


def provider_configured(settings: Settings, provider: str) -> bool:
    forced = forced_provider(settings)
    if forced is not None and provider != forced:
        return False  # 강제 모드: 강제 제공자 외엔 미설정 취급
    if provider == "ollama":
        return bool(settings.ollama_base_url)
    if provider == "anthropic":
        return bool(settings.anthropic_api_key)
    return False


def any_configured(settings: Settings) -> bool:
    return any(provider_configured(settings, p) for p in PROVIDERS)


def model_for(settings: Settings, provider: str) -> str:
    """대화용 모델."""
    if provider == "ollama":
        return settings.ollama_model
    return settings.anthropic_model


def light_model_for(settings: Settings, provider: str) -> str:
    """요약·분류 등 경량 작업용 모델."""
    if provider == "ollama":
        return settings.ollama_model
    return settings.anthropic_model_light


def uses_prompt_cache(provider: str) -> bool:
    # Anthropic만 cache_control(ephemeral) 지원. Ollama엔 보내지 않는다.
    return provider == "anthropic"


def request_extras(client) -> dict:
    """messages.create에 덧붙일 제공자별 kwargs.

    Ollama는 기본으로 thinking 블록을 먼저 생성해 출력 예산을 잠식한다 →
    ollama_thinking=False(기본)면 thinking={"type": "disabled"}를 보낸다.
    """
    if getattr(client, "church_disable_thinking", False) is True:
        return {"thinking": {"type": "disabled"}}
    return {}


def make_client(settings: Settings, provider: str = "ollama") -> AsyncAnthropic:
    timeout = timeout_for(settings, provider)
    http_client = _http_client(settings, timeout)
    common: dict = {"timeout": timeout}
    if http_client is not None:
        common["http_client"] = http_client
    if provider == "ollama":
        client = AsyncAnthropic(
            api_key=settings.ollama_api_key or _OLLAMA_DUMMY_KEY,
            base_url=settings.ollama_base_url,
            **common,
        )
        client.church_disable_thinking = not bool(getattr(settings, "ollama_thinking", False))
        return client
    kwargs: dict = {"api_key": settings.anthropic_api_key, **common}
    if settings.anthropic_base_url:
        kwargs["base_url"] = settings.anthropic_base_url
    return AsyncAnthropic(**kwargs)


def build_clients(settings: Settings) -> dict[str, AsyncAnthropic]:
    """설정된 제공자의 클라이언트만 생성해 {provider: client}로 반환."""
    return {p: make_client(settings, p) for p in PROVIDERS if provider_configured(settings, p)}


def resolve_provider(
    settings: Settings,
    clients: dict[str, AsyncAnthropic],
    *,
    conv=None,
) -> tuple[str, AsyncAnthropic] | tuple[None, None]:
    """대화/작업에 쓸 (provider, client) 결정.

    0) llm_force_provider 설정 시: 그 제공자만(클라이언트 없으면 (None, None)).
    1) conv.bot_provider(사용자가 @ollama/@claude로 명시 전환한 값)가 설정돼 있으면 우선.
    2) 기본 제공자(llm_default_provider, 기본 ollama).
    3) 위가 미설정이면 설정된 아무 클라이언트(= 폴백. 보통 anthropic).
    """
    forced = forced_provider(settings)
    if forced is not None:
        client = clients.get(forced)
        return (forced, client) if client is not None else (None, None)

    override = normalize_provider(conv.bot_provider) if conv is not None else None
    if override and override in clients:
        return override, clients[override]

    provider = default_provider(settings)
    client = clients.get(provider)
    if client is None and clients:
        provider, client = next(iter(clients.items()))
    if client is None:
        return None, None
    return provider, client


def llm_configured(settings: Settings) -> bool:
    return any_configured(settings)
