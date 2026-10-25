"""AI 행정 도우미 RAG 문서 청크 (PRD 5.12 FR-AI-02·05, 9.4, 8장 ai_documents).

권한별 접근 제한(FR-AI-05): visibility로 검색 대상을 거른다 —
public(방문자) / member(승인 교인) / full_member(is_full_member만). 교적·재정 문서는 색인하지 않는다.
embedding은 bge-m3 1024차원. PG에서는 pgvector, sqlite 테스트에서는 TEXT(항상 NULL).
"""
import datetime as dt

from sqlalchemy import DateTime, Index, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow
from app.models.vectortype import EmbeddingVector

DOC_VISIBILITIES = ("public", "member", "full_member")


class AiDocument(Base):
    __tablename__ = "ai_documents"
    __table_args__ = (Index("ix_ai_documents_source", "source_type", "source_id"),)

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    source_type: Mapped[str] = mapped_column(String(20))   # bulletin | post | faq | manual ...
    source_id: Mapped[str | None] = mapped_column(String(26))
    source_url: Mapped[str | None] = mapped_column(String(500))  # 답변 출처 링크(FR-AI-02)
    chunk_index: Mapped[int] = mapped_column(Integer, default=0)
    content: Mapped[str] = mapped_column(Text)
    visibility: Mapped[str] = mapped_column(String(12), default="member", server_default="member")
    embedding: Mapped[list[float] | None] = mapped_column(EmbeddingVector(1024), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
