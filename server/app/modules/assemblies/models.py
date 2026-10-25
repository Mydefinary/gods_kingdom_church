"""공동의회 — 안건 · 출석 · 거수 결과 · 회의록 버전 (PRD 5.10 FR-ASM-01~04, 8장).

30명 규모 단순화: 출석은 정회원 명단 체크박스, 의결은 현장 거수 결과(찬성·반대·기권 수)만 기록한다.
앱 전자투표·비밀투표(FR-ASM-05)는 정관 확인(Q9) 후 별도 테이블로 추가한다.
"""
import datetime as dt

from sqlalchemy import Boolean, DateTime, ForeignKey, Integer, String, Text, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow

ASSEMBLY_STATUSES = ("draft", "announced", "held", "closed")
AGENDA_RESULTS = ("pending", "passed", "rejected", "tabled")


class Assembly(Base):
    __tablename__ = "assemblies"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    title: Mapped[str] = mapped_column(String(100))
    held_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True))
    notice: Mapped[str | None] = mapped_column(Text)            # 소집 공고
    status: Mapped[str] = mapped_column(String(10), default="draft", server_default="draft")
    quorum: Mapped[int | None] = mapped_column(Integer)         # 정족수(명)
    created_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class AgendaItem(Base):
    __tablename__ = "agenda_items"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    assembly_id: Mapped[str] = mapped_column(ForeignKey("assemblies.id"), index=True)
    seq: Mapped[int] = mapped_column(Integer, default=1)
    title: Mapped[str] = mapped_column(String(200))
    description: Mapped[str | None] = mapped_column(Text)
    attachment_asset_id: Mapped[str | None] = mapped_column(
        ForeignKey("media_assets.id"), nullable=True
    )
    # 현장 거수 결과(FR-ASM-03). 표결 전에는 None.
    votes_for: Mapped[int | None] = mapped_column(Integer)
    votes_against: Mapped[int | None] = mapped_column(Integer)
    votes_abstain: Mapped[int | None] = mapped_column(Integer)
    result: Mapped[str] = mapped_column(String(10), default="pending", server_default="pending")


class AssemblyAttendance(Base):
    """출석 체크(FR-ASM-02) — 정회원 명단 체크박스."""

    __tablename__ = "assembly_attendance"

    assembly_id: Mapped[str] = mapped_column(ForeignKey("assemblies.id"), primary_key=True)
    member_id: Mapped[str] = mapped_column(ForeignKey("members.id"), primary_key=True)
    present: Mapped[bool] = mapped_column(Boolean, default=True, server_default=text("true"))
    checked_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    checked_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class AssemblyMinutes(Base):
    """회의록 버전(FR-ASM-04) — 서기 작성 → 담임목사 확정. 확정 후 수정은 새 버전 행."""

    __tablename__ = "assembly_minutes"
    __table_args__ = (UniqueConstraint("assembly_id", "version"),)

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    assembly_id: Mapped[str] = mapped_column(ForeignKey("assemblies.id"), index=True)
    version: Mapped[int] = mapped_column(Integer, default=1)
    body: Mapped[str] = mapped_column(Text)
    written_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    confirmed_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    confirmed_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
