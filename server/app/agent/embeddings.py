"""임베딩 클라이언트 — 메모리 의미검색용 텍스트 벡터화.

기본 프로바이더는 로컬 Ollama(bge-m3, 1024차원). 맥의 Ollama 게이트웨이가 아직
없거나 연결이 실패해도 전체 봇이 동작해야 하므로 **모든 실패는 graceful**:
None을 반환하고 경고 로그만 남긴다(예외를 던지지 않는다). 호출부는 None을 받으면
임베딩 없이 기존 최근 N개 폴백 경로를 탄다.

Ollama HTTP API:
    POST {base_url}/api/embeddings  {"model": ..., "prompt": ...}
    -> {"embedding": [float, ...]}

(선택) embedding_fallback='openai' 훅 — OpenAI 호환 /v1/embeddings 엔드포인트.
미설정이면 사용하지 않는다.
"""
from __future__ import annotations

import logging

import httpx

from app.config import Settings

logger = logging.getLogger(__name__)

_TIMEOUT = httpx.Timeout(10.0, connect=3.0)


def embedding_configured(settings: Settings) -> bool:
    """임베딩 프로바이더가 설정됐는지(=base_url 존재). 미설정이면 의미검색 전체 스킵."""
    return bool((settings.embedding_base_url or "").strip())


async def embed_text(settings: Settings, text: str) -> list[float] | None:
    """텍스트를 임베딩 벡터로 변환. 미설정·연결 실패·형식 오류 시 None(graceful).

    반환 벡터 차원이 settings.embedding_dim과 다르면 None(스키마 불일치 방지).
    """
    text = (text or "").strip()
    if not text:
        return None
    if not embedding_configured(settings):
        return None

    provider = (settings.embedding_provider or "ollama").strip().lower()
    try:
        if provider == "ollama":
            vec = await _embed_ollama(settings, text)
        elif provider == "openai":
            vec = await _embed_openai(settings, text)
        else:
            logger.warning("알 수 없는 임베딩 프로바이더: %s", provider)
            return None
    except Exception:
        # 연결 실패·타임아웃·JSON 오류 등 모든 예외를 흡수 — 봇 흐름 방해 금지.
        logger.warning("임베딩 생성 실패 (provider=%s) — 폴백 경로로 진행", provider, exc_info=True)
        # (선택) openai 폴백 훅: ollama 실패 시 한 번만 시도.
        if provider == "ollama" and (settings.embedding_fallback or "").strip().lower() == "openai":
            try:
                vec = await _embed_openai(settings, text)
            except Exception:
                logger.warning("임베딩 openai 폴백도 실패", exc_info=True)
                return None
        else:
            return None

    if not vec:
        return None
    if settings.embedding_dim and len(vec) != settings.embedding_dim:
        logger.warning(
            "임베딩 차원 불일치: got=%d expected=%d — 무시", len(vec), settings.embedding_dim
        )
        return None
    return vec


async def _embed_ollama(settings: Settings, text: str) -> list[float] | None:
    base = settings.embedding_base_url.rstrip("/")
    url = f"{base}/api/embeddings"
    payload = {"model": settings.embedding_model, "prompt": text}
    async with httpx.AsyncClient(timeout=_TIMEOUT) as cli:
        resp = await cli.post(url, json=payload)
        resp.raise_for_status()
        data = resp.json()
    vec = data.get("embedding")
    if isinstance(vec, list) and vec:
        return [float(x) for x in vec]
    return None


async def _embed_openai(settings: Settings, text: str) -> list[float] | None:
    """OpenAI 호환 /v1/embeddings (폴백 훅). base_url은 embedding_base_url 재사용."""
    base = settings.embedding_base_url.rstrip("/")
    url = f"{base}/v1/embeddings"
    headers = {}
    if (settings.embedding_api_key or "").strip():
        headers["Authorization"] = f"Bearer {settings.embedding_api_key}"
    payload = {"model": settings.embedding_model, "input": text}
    async with httpx.AsyncClient(timeout=_TIMEOUT) as cli:
        resp = await cli.post(url, json=payload, headers=headers)
        resp.raise_for_status()
        data = resp.json()
    items = data.get("data") or []
    if items and isinstance(items[0], dict):
        vec = items[0].get("embedding")
        if isinstance(vec, list) and vec:
            return [float(x) for x in vec]
    return None
