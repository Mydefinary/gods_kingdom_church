"""코어 테이블(계정·메신저·AI 사용량·알림 멱등) — 세바스찬에서 승계.

교회 도메인 테이블은 `app/modules/<모듈>/models.py`에 있고, 파일 맨 아래에서 import해
`Base.metadata`에 등록한다(alembic autogenerate·create_all이 전체 스키마를 보게).
"""
import datetime as dt

from sqlalchemy import (
    JSON,
    BigInteger,
    Boolean,
    Date,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, new_ulid, utcnow

__all__ = ["Base", "new_ulid", "utcnow"]


# ---------- 코어 ----------

class User(Base):
    """로그인 계정. 교인 단위 정보는 `members`(app.modules.members)에 있고 승인 시 연결된다."""

    __tablename__ = "users"
    __table_args__ = (
        # 소셜 로그인 매핑: (provider, sub) 조합은 전역 유일.
        # 둘 다 NULL인 일반(이메일/비번) 계정이 다수여도 NULL은 유니크 제약에서 충돌하지 않는다.
        UniqueConstraint(
            "oauth_provider", "oauth_sub", name="uq_users_oauth_provider"
        ),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    email: Mapped[str] = mapped_column(String(255), unique=True, index=True)
    # 봇 계정·소셜 전용 계정은 None (이메일/비번 컬럼은 nullable 유지)
    password_hash: Mapped[str | None] = mapped_column(String(255))
    nickname: Mapped[str] = mapped_column(String(50))
    bio: Mapped[str | None] = mapped_column(String(300))
    is_bot: Mapped[bool] = mapped_column(Boolean, default=False)
    # 이메일 인증 완료 여부. 가입 직후 False, 인증 링크 클릭 시 True.
    email_verified: Mapped[bool] = mapped_column(
        Boolean, default=False, server_default=text("false")
    )
    # 대화 승인제: True면 누구나 즉시 DM 개설 가능, False(기본)면 대화 요청 후 승인 필요.
    allow_all_dm: Mapped[bool] = mapped_column(
        Boolean, default=False, server_default=text("false")
    )
    # 봇 식별 키(봇 계정만 'main'). 사람 계정은 None.
    assistant_key: Mapped[str | None] = mapped_column(String(20))
    # ===== 가입 승인 큐(PRD FR-AUTH-02) — 세바스찬 초대코드 게이트를 대체 =====
    # pending(기본) → 관리자 승인 시 approved(+member_id 연결·역할 부여) / rejected.
    # 승인 전·거절은 방문자 권한(require_approved/require_roles에서 차단).
    approval_status: Mapped[str] = mapped_column(
        String(10), default="pending", server_default="pending", index=True
    )
    # 승인 시 연결되는 교인(members.id). 교인 1명당 계정 0..1개.
    member_id: Mapped[str | None] = mapped_column(
        ForeignKey("members.id"), unique=True, nullable=True
    )
    # 알림 시각 계산 기준 IANA 타임존. 교회는 사실상 Asia/Seoul 고정.
    timezone: Mapped[str] = mapped_column(
        String(40), default="Asia/Seoul", server_default="Asia/Seoul"
    )
    # 본인 프로필 사진(아바타) 스토리지 상대경로.
    # avatar_path: 원형 썸네일에 쓰이는 "표시본"(크롭 결과). 항상 1장.
    avatar_path: Mapped[str | None] = mapped_column(String(500))
    # 사용자가 올린 "원본" 사진의 스토리지 상대경로. "크게 보기"에 사용. 항상 1장.
    avatar_original_path: Mapped[str | None] = mapped_column(String(500))
    # ===== 소셜 로그인 =====
    # oauth_provider: 'google' | 'apple' | 'kakao'. 일반 가입 계정은 None.
    oauth_provider: Mapped[str | None] = mapped_column(String(20))
    # oauth_sub: 프로바이더가 부여한 안정적 subject id. 일반 계정은 None.
    oauth_sub: Mapped[str | None] = mapped_column(String(255))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class EmailVerification(Base):
    """이메일 인증 토큰. 원문은 저장하지 않고 SHA-256 해시만 보관."""

    __tablename__ = "email_verifications"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    # token_hash: 토큰 원문은 저장하지 않고 SHA-256 해시만 저장 (메일 외 노출 방지)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True))
    used_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class PasswordReset(Base):
    """비밀번호 재설정 토큰. 원문은 저장하지 않고 SHA-256 해시만 보관(EmailVerification과 동일 패턴)."""

    __tablename__ = "password_resets"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    # token_hash: 토큰 원문은 저장하지 않고 SHA-256 해시만 저장 (메일 외 노출 방지)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True))
    used_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Device(Base):
    __tablename__ = "devices"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    platform: Mapped[str] = mapped_column(String(20), default="unknown")
    fcm_token: Mapped[str | None] = mapped_column(String(512))
    refresh_token_hash: Mapped[str | None] = mapped_column(String(64), index=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    last_seen_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Conversation(Base):
    __tablename__ = "conversations"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    # dm | group | bot_dm (세바스찬) + group_cell(조별) | announcement(전체 공지) | full_member(정회원)
    type: Mapped[str] = mapped_column(String(20))
    title: Mapped[str | None] = mapped_column(String(100))
    # 이 대화에서 봇이 쓸 LLM 제공자(ollama | anthropic). None이면 설정 기본값(LLM_DEFAULT_PROVIDER).
    # @ollama/@claude 명령으로 명시 전환한 경우에만 값이 저장된다.
    bot_provider: Mapped[str | None] = mapped_column(String(10), nullable=True)
    # 고정 메시지 (텔레그램형). 메시지 삭제와 무관하게 단순 참조만 보관.
    pinned_message_id: Mapped[str | None] = mapped_column(String(26))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    # 대화 연속성: 롤링 요약
    summary: Mapped[str | None] = mapped_column(Text)
    summary_through_id: Mapped[str | None] = mapped_column(String(26))  # 요약이 커버한 마지막 메시지 id


class ConversationMember(Base):
    __tablename__ = "conversation_members"

    conversation_id: Mapped[str] = mapped_column(ForeignKey("conversations.id"), primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True, index=True)
    role: Mapped[str] = mapped_column(String(10), default="member")  # owner | member
    # 멤버별 대화 상태(텔레그램형): 음소거/고정/보관. 기존 행 백필 위해 server_default 지정.
    muted: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("false"))
    pinned: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("false"))
    archived: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("false"))
    joined_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class Message(Base):
    __tablename__ = "messages"
    __table_args__ = (
        UniqueConstraint("sender_id", "client_msg_id"),
        # BL-74: 대화별 메시지 페이지네이션(WHERE conversation_id=? ORDER BY id)·
        # sync 갭 복구·최근 N건 조회의 커버링 인덱스.
        Index("ix_messages_conversation_id_id", "conversation_id", "id"),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)  # ULID = 시간순 커서
    conversation_id: Mapped[str] = mapped_column(ForeignKey("conversations.id"), index=True)
    sender_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    content: Mapped[dict] = mapped_column(JSON)  # {type: text|image|card, ...}
    client_msg_id: Mapped[str | None] = mapped_column(String(36))
    reply_to: Mapped[str | None] = mapped_column(String(26))
    edited_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))  # 편집됨 표시
    deleted_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))  # 소프트 삭제
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class MessageReaction(Base):
    __tablename__ = "message_reactions"
    __table_args__ = (UniqueConstraint("message_id", "user_id", "emoji"),)

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    message_id: Mapped[str] = mapped_column(ForeignKey("messages.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    emoji: Mapped[str] = mapped_column(String(16))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class MessageRead(Base):
    __tablename__ = "message_reads"

    conversation_id: Mapped[str] = mapped_column(ForeignKey("conversations.id"), primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    last_read_message_id: Mapped[str] = mapped_column(String(26))
    updated_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow, onupdate=utcnow)


class Attachment(Base):
    __tablename__ = "attachments"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    message_id: Mapped[str | None] = mapped_column(ForeignKey("messages.id"), index=True)
    uploader_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    kind: Mapped[str] = mapped_column(String(10))  # image | file | audio
    storage_path: Mapped[str] = mapped_column(String(500))
    mime: Mapped[str] = mapped_column(String(100))
    size: Mapped[int] = mapped_column(Integer, default=0)
    # IMP-05 저장 용량 쿼터: 업로더별 누적 용량 집계용. 기존 행은 NULL → COALESCE로 0 취급.
    size_bytes: Mapped[int | None] = mapped_column(Integer, default=0)
    # IMP-05 소프트삭제: 쿼터 초과 정리 시 hidden_at 설정. NULL=정상, not-NULL=숨김.
    # 실제 스토리지 파일은 삭제하지 않음(복구 여지). 집계·다운로드에서 제외.
    hidden_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)



class AiJob(Base):
    __tablename__ = "ai_jobs"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    conversation_id: Mapped[str] = mapped_column(ForeignKey("conversations.id"))
    trigger_message_id: Mapped[str] = mapped_column(ForeignKey("messages.id"))
    kind: Mapped[str] = mapped_column(String(20), default="chat")
    status: Mapped[str] = mapped_column(String(10), default="pending", index=True)  # pending|running|done|error
    error: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    done_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))


class LlmUsage(Base):
    __tablename__ = "llm_usage"

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    job_id: Mapped[str | None] = mapped_column(ForeignKey("ai_jobs.id"))
    model: Mapped[str] = mapped_column(String(60))
    # 사용량을 발생시킨 비서 key(BL-34). 과거 데이터·비서 미상은 NULL.
    assistant_key: Mapped[str | None] = mapped_column(String(20), nullable=True)
    input_tokens: Mapped[int] = mapped_column(Integer, default=0)
    output_tokens: Mapped[int] = mapped_column(Integer, default=0)
    cache_read_tokens: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class UserQuota(Base):
    __tablename__ = "user_quotas"

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    period: Mapped[str] = mapped_column(String(6), primary_key=True)  # yyyymm
    token_limit: Mapped[int] = mapped_column(BigInteger)
    tokens_used: Mapped[int] = mapped_column(BigInteger, default=0)





class ReminderDispatch(Base):
    """능동 알림 발송 멱등 기록 — 같은 (대상·종류·시점·예정일) 알림을 두 번 보내지 않기 위한 가드.

    예: 생일 D-7 알림은 (ref_id=member_id, kind='birthday', milestone=7, due_date=올해생일)로 1회만.
    """

    __tablename__ = "reminder_dispatches"
    __table_args__ = (UniqueConstraint("kind", "ref_id", "milestone", "due_date"),)

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    kind: Mapped[str] = mapped_column(String(20))  # birthday | ...
    ref_id: Mapped[str] = mapped_column(String(26))  # 대상 엔티티 id (family_member 등)
    milestone: Mapped[int] = mapped_column(Integer)  # D-n (0=당일)
    due_date: Mapped[dt.date] = mapped_column(Date)  # 예정일(해당 연도 양력 환산일)
    sent_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class ConversationRequest(Base):
    """대화 요청 — allow_all_dm이 꺼진 상대에게 DM을 트려면 먼저 요청을 보내고 상대가 승인해야 한다.

    같은 (요청자, 대상)에 대해 pending 요청이 둘 이상 생기지 않도록 부분 유니크 인덱스로 막는다.
    (수락/거절된 과거 요청은 재요청을 허용해야 하므로 status='pending'일 때만 유니크.)
    """

    __tablename__ = "conversation_requests"
    __table_args__ = (
        Index(
            "uq_conversation_requests_pending",
            "requester_id",
            "target_id",
            unique=True,
            sqlite_where=text("status = 'pending'"),
            postgresql_where=text("status = 'pending'"),
        ),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    requester_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    target_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    status: Mapped[str] = mapped_column(
        String(10), default="pending", server_default="pending"
    )  # pending | accepted | rejected
    message: Mapped[str | None] = mapped_column(String(500))  # 첫 인사말 / 명함 메모
    # IMP-32: 요청자의 짧은 자기소개(≤20자). 수신자가 수락 판단에 활용. 서버에서 20자 truncate.
    intro: Mapped[str | None] = mapped_column(String(20))
    # 수락 시 개설된 dm conversation id (감사·중복수락 방지용)
    conversation_id: Mapped[str | None] = mapped_column(String(26))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    decided_at: Mapped[dt.datetime | None] = mapped_column(DateTime(timezone=True))


class UserBlock(Base):
    """사용자 차단 (BL-26) — blocker가 blocked를 차단해 DM 요청·신규 DM 개설을 막는다.

    적용:
      - 차단 상대가 보낸 DM 요청은 자동 거부(생성 시 차단 확인 → 무시/거부).
      - 차단 상대와의 신규 1:1 DM 개설을 막는다.
    (blocker, blocked) 한 쌍은 한 행만 — 유니크. 본인 차단은 API에서 400으로 막는다.
    """

    __tablename__ = "user_blocks"
    __table_args__ = (
        UniqueConstraint(
            "blocker_user_id", "blocked_user_id", name="uq_user_blocks_blocker_user_id"
        ),
        Index("ix_user_blocks_blocked", "blocked_user_id"),
    )

    id: Mapped[str] = mapped_column(String(26), primary_key=True, default=new_ulid)
    blocker_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    blocked_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


class MessageFeedback(Base):
    """봇 응답 평가(👍/👎) — 품질 개선 신호 수집."""

    __tablename__ = "message_feedback"

    message_id: Mapped[str] = mapped_column(ForeignKey("messages.id"), primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    rating: Mapped[int] = mapped_column(Integer)  # 1 | -1
    comment: Mapped[str | None] = mapped_column(String(500))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime(timezone=True), default=utcnow)


# ---------- 교회 도메인 모듈 테이블 등록 ----------
# 모듈 모델은 app.models.base만 import하므로 여기서 import해도 순환이 생기지 않는다.
# alembic env.py와 DEV_CREATE_ALL이 `app.models.Base.metadata` 하나로 전체 스키마를 본다.
from app.modules.members.models import Member, MemberRole, Role  # noqa: E402,F401
from app.modules.bulletins.models import Bulletin  # noqa: E402,F401
from app.modules.church_events.models import ChurchEvent, MediaAsset, TimelineItem  # noqa: E402,F401
from app.modules.prayers.models import PrayerIntercession, PrayerReminder, PrayerRequest  # noqa: E402,F401
from app.modules.cell_groups.models import CellGroup, GroupMember  # noqa: E402,F401
from app.modules.assemblies.models import (  # noqa: E402,F401
    AgendaItem,
    Assembly,
    AssemblyAttendance,
    AssemblyMinutes,
)
from app.modules.mirror.models import MirrorJob  # noqa: E402,F401
from app.modules.ai_admin.models import AiDocument  # noqa: E402,F401
from app.modules.audit.models import AuditLog  # noqa: E402,F401
