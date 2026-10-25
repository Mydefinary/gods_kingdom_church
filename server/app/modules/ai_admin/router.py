"""AI 행정 도우미 API (FR-AI-*) — Phase 3 스텁.

GET  /api/v1/ai-admin     — 색인된 RAG 문서 수(출처 유형별). 시스템 관리자 전용.
POST /api/v1/ai-admin/ask — 교회 자료 Q&A(RAG). 미구현(501).
TODO(Phase 3): 문서 색인 파이프라인(청크→bge-m3 임베딩), 권한별 검색 필터, 주보 초안·행사 안내문 초안.
"""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func, select

from app.api.deps import ApprovedUserDep, SessionDep, require_roles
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


@router.post("/ask", status_code=501)
async def ask(_user: ApprovedUserDep):
    raise HTTPException(status_code=501, detail="AI 행정 도우미는 Phase 3에서 제공됩니다")
