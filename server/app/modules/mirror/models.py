"""NAS 미러링 작업 (PRD FR-EVT-03·09, nas 문서 5장).

서버 스토리지(정본) → NAS(사본) 역방향 미러. 큐는 Redis Stream(settings.mirror_stream)이고,
이 테이블은 작업 상태·재시도 이력을 남겨 관리자 상태 화면(FR-ADM-07)의 "미러링 대기 건수"를 제공한다.
NAS가 꺼져 있으면 failed가 아니라 queued로 남겨 다음 주기에 재시도한다.
"""
import datetime as dt

from sqlalchemy import DateTime, ForeignKey, Index, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow

MIRROR_JOB_STATUSES = ("queued", "running", "done", "failed")


class MirrorJob(Base):
    __tablename__ = "mirror_jobs"
    __table_args__ = (Index("ix_mirror_jobs_status", "status"),)

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    media_asset_id: Mapped[str] = mapped_column(ForeignKey("media_assets.id"), index=True)
    target: Mapped[str] = mapped_column(String(20), default="nas", server_default="nas")
    dest_path: Mapped[str | None] = mapped_column(String(500))  # 예: church/10_정리/web/2027/...
    status: Mapped[str] = mapped_column(String(10), default="queued", server_default="queued")
    attempts: Mapped[int] = mapped_column(Integer, default=0, server_default="0")
    last_error: Mapped[str | None] = mapped_column(Text)
    next_attempt_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    updated_at: Mapped[dt.datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, onupdate=utcnow
    )
