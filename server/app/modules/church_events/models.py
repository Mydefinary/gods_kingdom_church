"""행사 앨범 · 10년 타임라인 · 미디어 자산 (PRD 5.2·5.4, 8장).

정본은 서버 스토리지(storage_path), NAS는 워커가 미러링하는 사본(nas_path, mirror_status).
사진은 업로드 시 EXIF(GPS) 제거가 요건이고, 얼굴이 보이는 사진은 초상권 동의가 전제다(consent_status).
"""
import datetime as dt

from sqlalchemy import Date, DateTime, ForeignKey, Index, Integer, String, Text, text
from sqlalchemy import Boolean
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow

VISIBILITIES = ("public", "member")                # 전체 공개 / 교인 전용
MIRROR_STATUSES = ("pending", "mirrored", "failed", "skipped")
CONSENT_STATUSES = ("not_required", "pending", "confirmed", "withdrawn")


class ChurchEvent(Base):
    """행사 앨범(행사명·날짜·장소·카테고리·공개 범위)."""

    __tablename__ = "church_events"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    title: Mapped[str] = mapped_column(String(100))
    event_date: Mapped[dt.date] = mapped_column(Date, index=True)
    location: Mapped[str | None] = mapped_column(String(100))
    category: Mapped[str | None] = mapped_column(String(30))   # 예: 수련회, 성탄, 창립기념
    description: Mapped[str | None] = mapped_column(Text)
    visibility: Mapped[str] = mapped_column(String(10), default="member", server_default="member")
    created_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class TimelineItem(Base):
    """10년의 기록 타임라인 항목(연도별, 행사 앨범 연결)."""

    __tablename__ = "timeline_items"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    year: Mapped[int] = mapped_column(Integer, index=True)
    title: Mapped[str] = mapped_column(String(100))
    summary: Mapped[str | None] = mapped_column(Text)
    event_id: Mapped[str | None] = mapped_column(ForeignKey("church_events.id"), nullable=True)
    cover_asset_id: Mapped[str | None] = mapped_column(
        ForeignKey("media_assets.id"), nullable=True
    )
    sort_order: Mapped[int] = mapped_column(Integer, default=0, server_default="0")
    published: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("false"))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class MediaAsset(Base):
    """사진·영상·PDF 자산 메타. 원본 파일 자체는 DB에 넣지 않는다."""

    __tablename__ = "media_assets"
    __table_args__ = (
        Index("ix_media_assets_mirror_status", "mirror_status"),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    kind: Mapped[str] = mapped_column(String(10))  # photo | video | pdf | youtube
    event_id: Mapped[str | None] = mapped_column(
        ForeignKey("church_events.id"), nullable=True, index=True
    )
    bulletin_id: Mapped[str | None] = mapped_column(
        ForeignKey("bulletins.id"), nullable=True, index=True
    )
    # 무결성·중복 판별용 SHA-256(hex 64자). 초기 적재 스크립트·월간 정합성 검사(FR-EVT-08·09)가 사용.
    sha256: Mapped[str | None] = mapped_column(String(64), index=True)
    original_filename: Mapped[str | None] = mapped_column(String(255))
    mime: Mapped[str | None] = mapped_column(String(100))
    size_bytes: Mapped[int | None] = mapped_column(Integer)
    # 서버 스토리지(정본) 상대경로 — 원본·WebP·썸네일.
    storage_path: Mapped[str | None] = mapped_column(String(500))
    webp_path: Mapped[str | None] = mapped_column(String(500))
    thumb_path: Mapped[str | None] = mapped_column(String(500))
    # NAS 원본 경로(예: church/00_원본/... 또는 church/10_정리/web/...). 미러 전에는 None.
    nas_path: Mapped[str | None] = mapped_column(String(500))
    youtube_id: Mapped[str | None] = mapped_column(String(20))
    taken_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))  # 촬영일(타임라인 정렬)
    caption: Mapped[str | None] = mapped_column(String(300))
    visibility: Mapped[str] = mapped_column(String(10), default="member", server_default="member")
    consent_status: Mapped[str] = mapped_column(
        String(15), default="not_required", server_default="not_required"
    )
    mirror_status: Mapped[str] = mapped_column(
        String(10), default="pending", server_default="pending"
    )
    mirrored_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    uploaded_by_user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
