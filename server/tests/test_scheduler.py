"""스케줄러 — 교인 생일 축하·기도 알림의 멱등 발송."""
import datetime as dt

import fakeredis.aioredis


def _seed_member_birthday(name, month, day):
    async def _go():
        from app.db import SessionLocal
        from app.models import Member

        async with SessionLocal() as session:
            m = Member(name=name, birth_month=month, birth_day=day)
            session.add(m)
            await session.commit()
            return m.id

    return _go


def _dispatch_birthdays(today):
    async def _go():
        from app.config import get_settings
        from app.db import SessionLocal
        from app.services.bot import get_bot_user
        from app.worker.scheduler import dispatch_birthdays

        r = fakeredis.aioredis.FakeRedis(decode_responses=True)
        async with SessionLocal() as session:
            bot = await get_bot_user(session, get_settings())
            return await dispatch_birthdays(session, r, get_settings(), bot, today)

    return _go


def test_birthday_dispatch_idempotent(client, make_user):
    make_user()  # 수신자(승인 교인) 최소 1명
    today = dt.date(2031, 3, 21)
    client.portal.call(_seed_member_birthday("생일자", 3, 21))
    first = client.portal.call(_dispatch_birthdays(today))
    assert first >= 1
    assert client.portal.call(_dispatch_birthdays(today)) == 0  # 같은 날 재실행은 0건


def test_prayer_reminder_dispatch_idempotent(client, make_user):
    u = make_user()
    # 월요일 21:00(서울) 알림, 21:10에 점검
    now_local = dt.datetime(2031, 3, 24, 21, 10, tzinfo=dt.timezone(dt.timedelta(hours=9)))
    now_utc = now_local.astimezone(dt.timezone.utc)

    async def _seed():
        from app.db import SessionLocal
        from app.models import PrayerReminder

        async with SessionLocal() as session:
            session.add(PrayerReminder(user_id=u["user"]["id"], weekdays=[0], remind_time="21:00"))
            await session.commit()

    async def _dispatch():
        from app.config import get_settings
        from app.db import SessionLocal
        from app.services.bot import get_bot_user
        from app.worker.scheduler import dispatch_prayer_reminders

        r = fakeredis.aioredis.FakeRedis(decode_responses=True)
        async with SessionLocal() as session:
            bot = await get_bot_user(session, get_settings())
            return await dispatch_prayer_reminders(session, r, get_settings(), bot, now_utc)

    client.portal.call(_seed)
    assert client.portal.call(_dispatch) >= 1
    assert client.portal.call(_dispatch) == 0
