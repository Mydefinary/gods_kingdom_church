"""교인 명부 — members · roles · member_roles (PRD 8장, 5.5·5.14).

데이터 최소화: 전화번호·주소·생년월일 전체·세례/입교 기록 컬럼은 **두지 않는다**.
생일은 본인이 입력한 경우에만 월·일(축하·기도 알림용)만 저장한다.
"""
import datetime as dt

from sqlalchemy import Boolean, DateTime, ForeignKey, SmallInteger, String, text
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow

# 기본 5종 + 보조 2종(PRD FR-AUTH-03). 다중 역할 가능. 정회원은 역할이 아니라 플래그.
BASE_ROLES = ("visitor", "member", "deacon", "pastor", "sysadmin")
AUX_ROLES = ("leader", "clerk")
ROLE_CODES = BASE_ROLES + AUX_ROLES
ROLE_NAMES_KO = {
    "visitor": "방문자",
    "member": "성도",
    "deacon": "집사",
    "pastor": "담임목사",
    "sysadmin": "시스템 관리자",
    "leader": "조장",
    "clerk": "서기",
}

MEMBER_STATUSES = ("active", "inactive", "left")


class Member(Base):
    """교인 단위. 계정(users) 없는 교인도 존재할 수 있다(어르신·학생 등). users ↔ 0..1."""

    __tablename__ = "members"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    name: Mapped[str] = mapped_column(String(50))
    # active | inactive | left
    status: Mapped[str] = mapped_column(String(10), default="active", server_default="active")
    # 공동의회 의결권 보유(정회원). 역할이 아니라 플래그 — 담임목사가 지정(FR-AUTH-04).
    is_full_member: Mapped[bool] = mapped_column(
        Boolean, default=False, server_default=text("false")
    )
    # 선택 생일(월·일만). 본인 입력 시에만. 연도·전체 생년월일은 저장하지 않는다.
    birth_month: Mapped[int | None] = mapped_column(SmallInteger, nullable=True)
    birth_day: Mapped[int | None] = mapped_column(SmallInteger, nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    updated_at: Mapped[dt.datetime] = mapped_column(
        DateTime(timezone=True), default=utcnow, onupdate=utcnow
    )


class Role(Base):
    """역할 코드표. 시드는 ROLE_CODES(서비스 기동 시 멱등 보장)."""

    __tablename__ = "roles"

    code: Mapped[str] = mapped_column(String(20), primary_key=True)
    name_ko: Mapped[str] = mapped_column(String(30))
    # base(기본 5종) | aux(보조 2종)
    kind: Mapped[str] = mapped_column(String(10), default="base")


class MemberRole(Base):
    """교인별 역할(다중). 부여자·부여일을 남긴다(감사 추적)."""

    __tablename__ = "member_roles"

    member_id: Mapped[str] = mapped_column(ForeignKey("members.id"), primary_key=True)
    role_code: Mapped[str] = mapped_column(ForeignKey("roles.code"), primary_key=True)
    granted_by_user_id: Mapped[str | None] = mapped_column(
        ForeignKey("users.id"), nullable=True
    )
    granted_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
