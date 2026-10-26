"""AI 행정 도우미 API (FR-AI-*).

GET  /api/v1/ai-admin      — 색인된 RAG 문서 수(출처 유형별). 시스템 관리자 전용.
POST /api/v1/ai-admin/chat — 공개 교회 안내 챗봇(FR-AI-04 단순 버전). 로그인 불필요.
     요청 {"message": str(앞뒤 공백 제거 후 1~500자), "history": [{"role": "user"|"assistant",
     "content": str(1000자 이하)}](선택, 최근 6개만 사용 — 초과분은 서버가 잘라낸다)} → 200 {"reply": str}.
     422 검증 실패 / 429 한도 초과(Retry-After 헤더) / 503 LLM 사용 불가·타임아웃·혼잡.
     지식은 content/교회-기본정보.md(RAG 없음). 질문·답변은 저장·로그하지 않는다(데이터 최소화).
     TODO: Turnstile 키 발급 후 봇 방지 검증 추가. 구현은 chatbot.py.
POST /api/v1/ai-admin/ask  — 교회 자료 Q&A(RAG). 미구현(501).
TODO(Phase 3): 문서 색인 파이프라인(청크→bge-m3 임베딩), 권한별 검색 필터, 주보 초안·행사 안내문 초안.
"""
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select

from app.api.auth import _client_ip
from app.api.deps import ApprovedUserDep, SessionDep, SettingsDep, get_redis, require_roles
from app.modules.ai_admin import chatbot
from app.modules.ai_admin.models import AiDocument

router = APIRouter(prefix="/api/v1/ai-admin", tags=["ai_admin"])


@router.get("", dependencies=[Depends(require_roles("sysadmin"))])
async def document_stats(session: SessionDep):
    rows = (
        await session.execute(
            select(AiDocument.source_type, func.count()).group_by(AiDocument.source_type)
        )
    ).all()
    return {"items": [{"source_type": t, "chunks": n} for t, n in rows]}


class ChatTurn(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(max_length=1000)


class ChatRequest(BaseModel):
    message: str
    # 개수 상한으로 거절하지 않고 서버에서 최근 6개로 자른다(클라이언트 편의).
    history: list[ChatTurn] = Field(default_factory=list)

    @field_validator("message")
    @classmethod
    def _strip_message(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("질문을 입력해 주세요")
        if len(v) > 500:
            raise ValueError("질문은 500자 이내로 입력해 주세요")
        return v


class ChatResponse(BaseModel):
    reply: str


@router.post("/chat", response_model=ChatResponse)
async def chat(body: ChatRequest, request: Request, settings: SettingsDep):
    try:
        await chatbot.enforce_rate_limit(get_redis(request), settings, _client_ip(request))
    except chatbot.ChatbotRateLimited as e:
        return JSONResponse(
            status_code=429,
            content={"detail": e.detail},
            headers={"Retry-After": str(e.retry_after)},
        )
    history = [t.model_dump() for t in body.history[-chatbot.HISTORY_MAX_ITEMS:]]
    try:
        reply = await chatbot.generate_reply(settings, body.message, history)
    except chatbot.ChatbotUnavailable as e:
        raise HTTPException(status_code=503, detail=e.detail)
    return ChatResponse(reply=reply)


@router.post("/ask", status_code=501)
async def ask(_user: ApprovedUserDep):
    raise HTTPException(status_code=501, detail="AI 행정 도우미는 Phase 3에서 제공됩니다")
