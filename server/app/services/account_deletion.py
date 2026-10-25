"""회원 탈퇴(계정 영구 삭제) 서비스 — DELETE /api/v1/me 의 핵심 로직 (FR-AUTH-07).

데이터 삭제권: 현재 사용자의 계정과 "본인 소유" 데이터를 영구 삭제한다.

설계 원칙 (FK 안전 / 공유 데이터 보존) — 세바스찬 승계:
- 모델에 ondelete 캐스케이드가 없고 운영 DB(Postgres)는 FK를 강제하므로
  **명시적 순서(자식 → 부모)** 로 삭제한다. 마지막에 User 행을 삭제한다.
- "본인 소유" 데이터만 지운다. 모든 쿼리를 user.id 로 스코프한다.
- 공유/그룹 대화는 보존하고 본인 멤버십·본인 메시지만 제거한다. 본인 bot_dm은 통째 삭제.
- 첨부 파일은 DB 행 삭제 전에 스토리지 객체를 best-effort 로 지운다(실패 무시).
- 교회 기록(주보·행사·공동의회·감사 로그 등)의 작성자/처리자 FK는 NULL로 분리해 기록을 보존한다.
- 교인 명부(members)는 계정이 아니라 교회 명부이므로 삭제하지 않는다(계정 연결만 끊긴다).
  명부에서의 삭제는 관리자가 교적부 절차로 처리한다(PRD 5.14).
- 호출자(엔드포인트)가 단일 트랜잭션으로 감싸 commit/rollback 을 책임진다.
"""
from __future__ import annotations

from sqlalchemy import delete, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.models import (
    AiJob,
    Assembly,
    AssemblyAttendance,
    AssemblyMinutes,
    Attachment,
    AuditLog,
    Bulletin,
    ChurchEvent,
    Conversation,
    ConversationMember,
    ConversationRequest,
    Device,
    EmailVerification,
    LlmUsage,
    MediaAsset,
    MemberRole,
    Message,
    MessageFeedback,
    MessageReaction,
    MessageRead,
    PasswordReset,
    PrayerIntercession,
    PrayerReminder,
    PrayerRequest,
    ReminderDispatch,
    User,
    UserBlock,
    UserQuota,
)
from app.storage import get_storage


async def delete_user(session: AsyncSession, settings: Settings, user: User) -> None:
    """user 의 계정과 본인 소유 데이터를 영구 삭제한다(FK 안전 순서). flush 까지만 수행."""
    uid = user.id

    # 0) 스토리지 파일 best-effort 삭제 (DB 행 삭제 전에 경로를 회수)
    storage = get_storage(settings)
    storage_paths: list[str] = []
    att_paths = (
        await session.execute(
            select(Attachment.storage_path).where(Attachment.uploader_id == uid)
        )
    ).scalars().all()
    storage_paths.extend(p for p in att_paths if p)
    storage_paths.extend(p for p in (user.avatar_path, user.avatar_original_path) if p)
    for path in storage_paths:
        try:
            storage.delete(path)
        except Exception:
            pass  # best-effort: 스토리지 실패가 계정 삭제를 막지 않는다.

    # 1) 메시지 그래프 정리 (자식 → 부모)
    my_message_ids = list(
        (await session.execute(select(Message.id).where(Message.sender_id == uid))).scalars().all()
    )
    bot_dm_conv_ids = list(
        (
            await session.execute(
                select(Conversation.id)
                .join(ConversationMember, ConversationMember.conversation_id == Conversation.id)
                .where(ConversationMember.user_id == uid, Conversation.type == "bot_dm")
            )
        ).scalars().all()
    )
    # bot_dm 안의 봇 메시지도 같이 지워지므로 그 메시지들에 달린 반응·피드백도 먼저 정리.
    bot_dm_message_ids: list[str] = []
    if bot_dm_conv_ids:
        bot_dm_message_ids = list(
            (
                await session.execute(
                    select(Message.id).where(Message.conversation_id.in_(bot_dm_conv_ids))
                )
            ).scalars().all()
        )
    target_ids = list(set(my_message_ids) | set(bot_dm_message_ids))
    if target_ids:
        await session.execute(delete(MessageReaction).where(MessageReaction.message_id.in_(target_ids)))
        await session.execute(delete(MessageFeedback).where(MessageFeedback.message_id.in_(target_ids)))
        # 이 메시지를 트리거로 한 AI 작업(및 그 사용량)도 정리 — ai_jobs.trigger_message_id FK.
        job_ids = select(AiJob.id).where(AiJob.trigger_message_id.in_(target_ids))
        await session.execute(delete(LlmUsage).where(LlmUsage.job_id.in_(job_ids)))
        await session.execute(delete(AiJob).where(AiJob.trigger_message_id.in_(target_ids)))
    await session.execute(delete(MessageReaction).where(MessageReaction.user_id == uid))
    await session.execute(delete(MessageFeedback).where(MessageFeedback.user_id == uid))
    await session.execute(delete(MessageRead).where(MessageRead.user_id == uid))

    # 첨부: 메시지 FK(attachments.message_id) → 메시지 삭제 전에 처리.
    await session.execute(delete(Attachment).where(Attachment.uploader_id == uid))
    if target_ids:
        await session.execute(
            update(Attachment).where(Attachment.message_id.in_(target_ids)).values(message_id=None)
        )

    if bot_dm_conv_ids:
        await session.execute(delete(Message).where(Message.conversation_id.in_(bot_dm_conv_ids)))
        await session.execute(delete(MessageRead).where(MessageRead.conversation_id.in_(bot_dm_conv_ids)))
        await session.execute(
            delete(ConversationMember).where(ConversationMember.conversation_id.in_(bot_dm_conv_ids))
        )
    await session.execute(delete(Message).where(Message.sender_id == uid))
    await session.execute(delete(ConversationMember).where(ConversationMember.user_id == uid))
    if bot_dm_conv_ids:
        await session.execute(delete(Conversation).where(Conversation.id.in_(bot_dm_conv_ids)))

    # 2) AI 사용량 (llm_usage → ai_jobs)
    await session.execute(delete(LlmUsage).where(LlmUsage.user_id == uid))
    await session.execute(delete(AiJob).where(AiJob.user_id == uid))
    await session.execute(delete(UserQuota).where(UserQuota.user_id == uid))

    # 3) 기도: 본인 알림·중보 기록, 본인이 작성한 기도 제목(달린 중보·알림 먼저)
    my_prayer_ids = select(PrayerRequest.id).where(PrayerRequest.author_user_id == uid)
    await session.execute(delete(PrayerReminder).where(PrayerReminder.user_id == uid))
    await session.execute(delete(PrayerReminder).where(PrayerReminder.prayer_request_id.in_(my_prayer_ids)))
    await session.execute(delete(PrayerIntercession).where(PrayerIntercession.user_id == uid))
    await session.execute(
        delete(PrayerIntercession).where(PrayerIntercession.prayer_request_id.in_(my_prayer_ids))
    )
    await session.execute(delete(PrayerRequest).where(PrayerRequest.author_user_id == uid))
    await session.execute(delete(ReminderDispatch).where(ReminderDispatch.user_id == uid))

    # 4) 관계 — 대화요청·차단(양방향)
    await session.execute(
        delete(ConversationRequest).where(
            or_(ConversationRequest.requester_id == uid, ConversationRequest.target_id == uid)
        )
    )
    await session.execute(
        delete(UserBlock).where(or_(UserBlock.blocker_user_id == uid, UserBlock.blocked_user_id == uid))
    )

    # 5) 교회 기록 보존 — 작성자/처리자 FK를 NULL로 분리
    for model, col in (
        (Bulletin, "created_by_user_id"),
        (ChurchEvent, "created_by_user_id"),
        (MediaAsset, "uploaded_by_user_id"),
        (Assembly, "created_by_user_id"),
        (AssemblyAttendance, "checked_by_user_id"),
        (AssemblyMinutes, "written_by_user_id"),
        (AssemblyMinutes, "confirmed_by_user_id"),
        (MemberRole, "granted_by_user_id"),
        (AuditLog, "actor_user_id"),
    ):
        column = getattr(model, col)
        await session.execute(update(model).where(column == uid).values({col: None}))

    # 6) 인증/세션 — 이메일 인증·비번재설정·디바이스(refresh 토큰)
    await session.execute(delete(EmailVerification).where(EmailVerification.user_id == uid))
    await session.execute(delete(PasswordReset).where(PasswordReset.user_id == uid))
    await session.execute(delete(Device).where(Device.user_id == uid))

    # 7) 마지막: User 행 삭제 (members 행은 보존 — 위 docstring 참조)
    await session.execute(delete(User).where(User.id == uid))
    await session.flush()
