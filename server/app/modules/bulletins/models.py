"""주보 메타 (PRD 5.3 FR-BUL-*, 8장 bulletins).

PDF 파일 자체는 media_assets(kind='pdf', bulletin_id=…)로 관리하고 여기에는 메타·추출 텍스트만 둔다.
search_vector는 PostgreSQL tsvector(전문 검색 색인). sqlite 테스트에서는 TEXT로 대체된다.
"""
import datetime as dt

from sqlalchemy import Date, DateTime, ForeignKey, Index, Integer, String, Text
from sqlalchemy.dialects.postgresql import TSVECTOR
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow


class Bulletin(Base):
    __tablename__ = "bulletins"
    __table_args__ = (
        Index("ix_bulletins_search_vector", "search_vector", postgresql_using="gin"),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    # 주일 날짜 — 주보 1부 = 주일 1개.
    service_date: Mapped[dt.date] = mapped_column(Date, unique=True, index=True)
    year: Mapped[int] = mapped_column(Integer, index=True)
    week: Mapped[int] = mapped_column(Integer)  # ISO 주차(연·주차 자동 분류)
    title: Mapped[str | None] = mapped_column(String(100))
    extracted_text: Mapped[str | None] = mapped_column(Text)  # PDF 텍스트 추출 결과(검색·본문 HTML용)
    search_vector: Mapped[str | None] = mapped_column(
        TSVECTOR().with_variant(Text(), "sqlite"), nullable=True
    )
    visibility: Mapped[str] = mapped_column(String(10), default="public", server_default="public")
    published_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
