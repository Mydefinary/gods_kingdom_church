"""감사 로그 — 누가 언제 무엇을 바꾸거나 열람했는지 (PRD 8장 audit_logs, FR-ADM-04)."""
import datetime as dt

from sqlalchemy import DateTime, ForeignKey, Index, String
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow


class AuditLog(Base):
    __tablename__ = "audit_logs"
    __table_args__ = (
        Index("ix_audit_logs_target", "target_type", "target_id"),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    actor_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    action: Mapped[str] = mapped_column(String(50))          # 예: signup.approve, member.view
    target_type: Mapped[str] = mapped_column(String(30))     # 예: user, member, bulletin
    target_id: Mapped[str | None] = mapped_column(String(26), nullable=True)
    summary: Mapped[str | None] = mapped_column(String(500), nullable=True)  # 변경 요약(민감값 금지)
    ip: Mapped[str | None] = mapped_column(String(45), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, index=True
    )
