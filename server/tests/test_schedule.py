"""반복 일정 발생일 계산(domain.schedule) — 순수 도메인."""
import datetime as dt
from zoneinfo import ZoneInfo

import pytest

from app.domain.schedule import next_occurrence, occurs_on

SEOUL = ZoneInfo("Asia/Seoul")


def _seoul_today():
    return dt.datetime.now(SEOUL).date()


# ────────────────────────────────────────────────────────────────────
# 1. domain — occurs_on
# ────────────────────────────────────────────────────────────────────

def _utc(y, mo, d, h=0, mi=0):
    return dt.datetime(y, mo, d, h, mi, tzinfo=dt.timezone.utc)


def test_occurs_on_none_same_day():
    # none: start 날짜와 target이 같으면 True
    start = _utc(2026, 6, 20, 5, 0)  # 2026-06-20 05:00 UTC = 서울 14:00
    target = dt.date(2026, 6, 20)
    assert occurs_on(start, "none", target, SEOUL) is True


def test_occurs_on_none_different_day():
    start = _utc(2026, 6, 20, 5, 0)
    target = dt.date(2026, 6, 21)
    assert occurs_on(start, "none", target, SEOUL) is False


def test_occurs_on_daily():
    start = _utc(2026, 6, 20, 5, 0)
    assert occurs_on(start, "daily", dt.date(2026, 6, 21), SEOUL) is True
    assert occurs_on(start, "daily", dt.date(2026, 6, 20), SEOUL) is True
    # start 이전이면 False
    assert occurs_on(start, "daily", dt.date(2026, 6, 19), SEOUL) is False


def test_occurs_on_weekly():
    # 2026-06-20 서울 기준 토요일
    start = _utc(2026, 6, 20, 5, 0)  # 서울 14:00 토요일
    # 다음 주 토요일
    assert occurs_on(start, "weekly", dt.date(2026, 6, 27), SEOUL) is True
    # 다른 요일
    assert occurs_on(start, "weekly", dt.date(2026, 6, 21), SEOUL) is False  # 일요일


def test_occurs_on_yearly():
    # 매년 6월 20일
    start = _utc(2026, 6, 20, 5, 0)
    assert occurs_on(start, "yearly", dt.date(2027, 6, 20), SEOUL) is True
    assert occurs_on(start, "yearly", dt.date(2027, 6, 21), SEOUL) is False
    # 이전 날짜는 False
    assert occurs_on(start, "yearly", dt.date(2025, 6, 20), SEOUL) is False


def test_occurs_on_yearly_leap_day():
    # 2000-02-28 15:00 UTC = 서울 2000-02-29 00:00 (윤년) → start_local.date() = 2/29
    # 평년(2001)에는 2/28에 발생해야 함 (관대 처리: day-1 fallback)
    start = _utc(2000, 2, 28, 15, 0)  # 서울 2000-02-29 00:00
    assert occurs_on(start, "yearly", dt.date(2001, 2, 28), SEOUL) is True
    # 윤년(2004)에는 2/29에 발생
    assert occurs_on(start, "yearly", dt.date(2004, 2, 29), SEOUL) is True


# ────────────────────────────────────────────────────────────────────
# 2. domain — next_occurrence
# ────────────────────────────────────────────────────────────────────

def _seoul_now(y, mo, d, h=9, mi=0):
    return dt.datetime(y, mo, d, h, mi, tzinfo=SEOUL)


def test_next_occurrence_none_future():
    start = _utc(2026, 6, 25, 5, 0)  # 서울 14:00
    now = _seoul_now(2026, 6, 20)
    nxt = next_occurrence(start, "none", now, SEOUL)
    assert nxt is not None
    assert nxt.date() == dt.date(2026, 6, 25)


def test_next_occurrence_none_past():
    start = _utc(2026, 6, 10, 5, 0)
    now = _seoul_now(2026, 6, 20)
    assert next_occurrence(start, "none", now, SEOUL) is None


def test_next_occurrence_weekly():
    # 매주 토요일 14:00 서울 → 2026-06-20(토) 14:00 서울
    start = _utc(2026, 6, 20, 5, 0)  # UTC 05:00 = 서울 14:00 (토)
    # now가 토요일 15:00이면 이미 지났으므로 다음 주 토요일
    now = _seoul_now(2026, 6, 20, 15, 0)
    nxt = next_occurrence(start, "weekly", now, SEOUL)
    assert nxt is not None
    assert nxt.date() == dt.date(2026, 6, 27)
    assert nxt.weekday() == 5  # 토요일


def test_next_occurrence_yearly():
    start = _utc(2026, 6, 20, 5, 0)
    now = _seoul_now(2026, 6, 21)  # 이미 지남
    nxt = next_occurrence(start, "yearly", now, SEOUL)
    assert nxt is not None
    assert nxt.date() == dt.date(2027, 6, 20)
