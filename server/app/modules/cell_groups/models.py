"""조 · 조원 (PRD 5.9 FR-GRP-01·02, 8장 cell_groups/group_members).

기수(term) 변경 이력은 group_members의 joined_at/left_at으로 보존한다(행을 지우지 않는다).
조별 대화방은 conversations(type='group_cell')과 1:1로 연결된다(FR-MSG-02).
"""
import datetime as dt

from sqlalchemy import Boolean, DateTime, ForeignKey, String, text
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow


class CellGroup(Base):
    __tablename__ = "cell_groups"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    name: Mapped[str] = mapped_column(String(50))
    term: Mapped[str] = mapped_column(String(20))  # 기수(예: 2027-1)
    active: Mapped[bool] = mapped_column(Boolean, default=True, server_default=text("true"))
    conversation_id: Mapped[str | None] = mapped_column(
        ForeignKey("conversations.id"), unique=True, nullable=True
    )
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class GroupMember(Base):
    __tablename__ = "group_members"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    cell_group_id: Mapped[str] = mapped_column(ForeignKey("cell_groups.id"), index=True)
    member_id: Mapped[str] = mapped_column(ForeignKey("members.id"), index=True)
    is_leader: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("false"))
    term: Mapped[str] = mapped_column(String(20))
    joined_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    left_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
