"""능동 알림 스케줄러 — 교인 생일 축하 알림 + 기도 알림(FR-PRY-02, FR-CHR-03).

워커 프로세스에 asyncio.create_task로 함께 띄운다(별도 프로세스 불필요).
중복 발송은 ReminderDispatch 유니크 제약(kind, ref_id, milestone, due_date)으로 막는다
(여러 워커가 떠도 1회만). 메시지는 각 사용자의 도우미 봇 DM으로 보내고, FCM 푸시는
send_message가 오프라인 기기에 발송한다.

세바스찬의 가족 생일·복약·일정·정기업무·야간 사전계산·캘린더 동기화 디스패치는 제거했다.
"""
import asyncio
import datetime as dt
import logging
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.config import Settings
from app.db import SessionLocal
from app.domain.birthdays import upcoming_birthdays
from app.domain.timeutil import parse_hhmm
from app.models import (
    Conversation,
    ConversationMember,
    Member,
    PrayerReminder,
    PrayerRequest,
    ReminderDispatch,
    User,
)
from app.services.bot import get_bot_user
from app.services.messages import send_message

logger = logging.getLogger(__name__)

CHECK_INTERVAL_S = 600           # 10분마다 점검(기도 알림 시각 정밀도 ≈ 10분, dedup이 중복 흡수)
MORNING_HOUR = 9                 # 생일 알림은 교회 로컬(Asia/Seoul) 오전 9시 이후에만 발송
PRAYER_MAX_LATE_MIN = 60         # 기도 알림 슬롯이 지나도 60분 내면 발송(그 이후는 스킵)
CHURCH_TZ = "Asia/Seoul"


def _tz(name: str | None) -> ZoneInfo:
    try:
        return ZoneInfo(name or CHURCH_TZ)
    except (ZoneInfoNotFoundError, ValueError):
        return ZoneInfo(CHURCH_TZ)


class _MemberBirthday:
    """domain.birthdays.upcoming_birthdays 입력 어댑터 — 월·일만 있는 교인 생일(양력)."""

    def __init__(self, m: Member):
        self.id = m.id
        self.name = m.name
        # 연도 없는 부분 날짜("-MM-DD") — parse_md가 (None, month, day)로 해석한다.
        self.birth_date = f"-{m.birth_month:02d}-{m.birth_day:02d}"
        self.birth_calendar = "solar"
        self.lunar_leap = False


def birthday_text(name: str) -> str:
    return f"🎂 오늘은 {name} 님의 생일이에요. 축하와 기도로 함께해 주세요!"


async def _bot_dm_for(session, user_id: str) -> str | None:
    """사용자의 도우미 봇 DM(bot_dm) 대화 ID. 없으면 None."""
    return (
        await session.execute(
            select(Conversation.id)
            .join(ConversationMember, ConversationMember.conversation_id == Conversation.id)
            .where(Conversation.type == "bot_dm", ConversationMember.user_id == user_id)
            .order_by(Conversation.id)
            .limit(1)
        )
    ).scalars().first()


async def _claim(session, *, user_id: str, kind: str, ref_id: str, milestone: int,
                 due_date: dt.date) -> bool:
    """멱등 발송권 선점. 이미 발송된 알림이면 False."""
    session.add(
        ReminderDispatch(user_id=user_id, kind=kind, ref_id=ref_id,
                         milestone=milestone, due_date=due_date)
    )
    try:
        await session.commit()
        return True
    except IntegrityError:
        await session.rollback()
        return False


async def dispatch_birthdays(session, redis, settings: Settings, bot, today: dt.date) -> int:
    """오늘(D-0) 생일인 교인을 승인 교인 전원의 도우미 DM으로 알린다(생일 1건당 1회)."""
    members = (
        await session.execute(
            select(Member).where(
                Member.status == "active",
                Member.birth_month.is_not(None),
                Member.birth_day.is_not(None),
            )
        )
    ).scalars().all()
    todays = upcoming_birthdays([_MemberBirthday(m) for m in members], today, 0)
    if not todays:
        return 0
    bot_id = bot.id
    recipients = (
        await session.execute(
            select(User.id).where(User.is_bot.is_(False), User.approval_status == "approved")
        )
    ).scalars().all()
    sent = 0
    for b in todays:
        if not await _claim(session, user_id=bot_id, kind="birthday", ref_id=b.member_id,
                            milestone=0, due_date=b.next_date):
            continue
        # rollback/commit 후 만료된 bot 인스턴스 재로드(MissingGreenlet 방지).
        bot = await get_bot_user(session, settings)
        for uid in recipients:
            conv_id = await _bot_dm_for(session, uid)
            if conv_id is None:
                continue
            await send_message(
                session, redis, settings, conversation_id=conv_id, sender=bot,
                content={"type": "text", "text": birthday_text(b.name)},
            )
            sent += 1
    return sent


async def dispatch_prayer_reminders(
    session, redis, settings: Settings, bot, now_utc: dt.datetime
) -> int:
    """요일·시각이 도래한 기도 알림을 사용자 도우미 DM으로 발송(슬롯당 1회)."""
    # rollback(중복 발송 감지)이 세션 객체를 만료시키므로 필요한 값은 먼저 튜플로 스냅샷한다.
    rows = (
        await session.execute(
            select(
                PrayerReminder.id, PrayerReminder.user_id, PrayerReminder.prayer_request_id,
                PrayerReminder.weekdays, PrayerReminder.remind_time,
                User.timezone, User.approval_status,
            )
            .join(User, User.id == PrayerReminder.user_id)
            .where(PrayerReminder.active.is_(True))
        )
    ).all()
    sent = 0
    for reminder_id, user_id, prayer_id, weekdays, remind_time, tzname, status in rows:
        if status != "approved":
            continue
        now_local = now_utc.astimezone(_tz(tzname))
        today = now_local.date()
        if now_local.weekday() not in (weekdays or []):
            continue
        t = parse_hhmm(remind_time)
        if t is None:
            continue
        slot = dt.datetime.combine(today, t, tzinfo=now_local.tzinfo)
        late_min = (now_local - slot).total_seconds() / 60
        if late_min < 0 or late_min > PRAYER_MAX_LATE_MIN:
            continue
        if not await _claim(session, user_id=user_id, kind="prayer", ref_id=reminder_id,
                            milestone=t.hour * 100 + t.minute, due_date=today):
            continue
        bot = await get_bot_user(session, settings)
        conv_id = await _bot_dm_for(session, user_id)
        if conv_id is None:
            continue
        title = None
        if prayer_id:
            pr = await session.get(PrayerRequest, prayer_id)
            title = pr.title if pr is not None else None
        text = f"🙏 기도 시간이에요 — {title}" if title else "🙏 기도 시간이에요. 잠시 마음을 모아 기도해요."
        await send_message(
            session, redis, settings, conversation_id=conv_id, sender=bot,
            content={"type": "text", "text": text},
        )
        sent += 1
    return sent


async def run_once(redis, settings: Settings) -> int:
    """스케줄러 1회 점검. 발송 건수 반환. 개별 실패는 로그만 남기고 계속."""
    sent = 0
    now_utc = dt.datetime.now(dt.timezone.utc)
    async with SessionLocal() as session:
        try:
            bot = await get_bot_user(session, settings)
        except RuntimeError:
            logger.warning("scheduler: bot user 미시딩 — 건너뜀")
            return 0
        church_now = now_utc.astimezone(_tz(CHURCH_TZ))
        if church_now.hour >= MORNING_HOUR:
            try:
                sent += await dispatch_birthdays(session, redis, settings, bot, church_now.date())
            except Exception:
                logger.exception("scheduler: birthday dispatch failed")
                await session.rollback()
        try:
            sent += await dispatch_prayer_reminders(session, redis, settings, bot, now_utc)
        except Exception:
            logger.exception("scheduler: prayer dispatch failed")
            await session.rollback()
    return sent


async def run_scheduler(redis, settings: Settings) -> None:
    """워커 수명 동안 CHECK_INTERVAL_S마다 run_once."""
    logger.info("scheduler started (interval=%ss)", CHECK_INTERVAL_S)
    while True:
        try:
            n = await run_once(redis, settings)
            if n:
                logger.info("scheduler: %d건 발송", n)
        except Exception:
            logger.exception("scheduler loop error")
        await asyncio.sleep(CHECK_INTERVAL_S)
