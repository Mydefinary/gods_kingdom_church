"""기도 제목 · 중보 응답 · 알림 스케줄 (PRD 5.8 FR-PRY-*, 8장).

알림 중복 방지는 코어 `reminder_dispatches`(kind='prayer') 멱등 기록을 재사용한다(FR-PRY-02).
"""
import datetime as dt

from sqlalchemy import JSON, Boolean, Date, DateTime, ForeignKey, String, Text, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow

PRAYER_VISIBILITIES = ("private", "group", "all")   # 나만 / 조 / 전체
PRAYER_STATUSES = ("open", "answered", "closed")


class PrayerRequest(Base):
    __tablename__ = "prayer_requests"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    member_id: Mapped[str] = mapped_column(ForeignKey("members.id"), index=True)  # 작성 교인
    author_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    title: Mapped[str] = mapped_column(String(100))
    content: Mapped[str | None] = mapped_column(Text)
    visibility: Mapped[str] = mapped_column(String(10), default="private", server_default="private")
    # visibility='group'일 때 대상 조.
    cell_group_id: Mapped[str | None] = mapped_column(ForeignKey("cell_groups.id"), nullable=True)
    ends_on: Mapped[dt.date | None] = mapped_column(Date)   # 종료일(지나면 목록에서 내림)
    status: Mapped[str] = mapped_column(String(10), default="open", server_default="open")
    answered_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class PrayerIntercession(Base):
    """중보 응답 "기도했어요"(FR-PRY-03). 명단은 작성자만 볼 수 있다(API에서 제한)."""

    __tablename__ = "prayer_intercessions"
    __table_args__ = (UniqueConstraint("prayer_request_id", "user_id"),)

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    prayer_request_id: Mapped[str] = mapped_column(ForeignKey("prayer_requests.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class PrayerReminder(Base):
    """요일·시각 지정 기도 알림(FR-PRY-02). 시각은 사용자 로컬 'HH:MM'."""

    __tablename__ = "prayer_reminders"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    # None이면 특정 제목 없는 일반 기도 알림.
    prayer_request_id: Mapped[str | None] = mapped_column(
        ForeignKey("prayer_requests.id"), nullable=True
    )
    weekdays: Mapped[list] = mapped_column(JSON, default=list)  # [0..6] 월=0
    remind_time: Mapped[str] = mapped_column(String(5))          # 'HH:MM'
    active: Mapped[bool] = mapped_column(Boolean, default=True, server_default=text("true"))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
