"""생일(양/음력) 다음 도래일 계산 — 순수 도메인(교인 생일 축하 알림에 사용)."""
import datetime as dt
import uuid

from app.domain.birthdays import (
    compute_next,
    next_lunar_occurrence,
    next_solar_occurrence,
    parse_md,
    upcoming_birthdays,
)


# ---------- 순수 도메인 ----------

def test_parse_md():
    assert parse_md("1990-03-21") == (1990, 3, 21)
    assert parse_md("--03-21") is None      # 연 없는 형식은 부분날짜 규칙상 미지원
    assert parse_md("1990") is None
    assert parse_md("1990-03") is None
    assert parse_md(None) is None


def test_next_solar_occurrence_wraps_year():
    today = dt.date(2026, 6, 20)
    # 이미 지난 생일 → 내년
    assert next_solar_occurrence(3, 21, today) == dt.date(2027, 3, 21)
    # 아직 안 온 생일 → 올해
    assert next_solar_occurrence(12, 25, today) == dt.date(2026, 12, 25)
    # 오늘이면 오늘
    assert next_solar_occurrence(6, 20, today) == dt.date(2026, 6, 20)


def test_next_solar_leapday_fallback():
    # 2월 29일생: 평년엔 2/28로 보정
    today = dt.date(2026, 1, 1)  # 2026 평년
    assert next_solar_occurrence(2, 29, today) == dt.date(2026, 2, 28)


def test_lunar_conversion_known():
    # 음력 2026-01-06 = 양력 2026-02-22 (라이브러리 검증값)
    today = dt.date(2026, 1, 1)
    assert next_lunar_occurrence(1, 6, False, today) == dt.date(2026, 2, 22)


def test_compute_next_age():
    today = dt.date(2026, 6, 20)
    nxt, year = compute_next("1990-12-25", "solar", False, today)
    assert nxt == dt.date(2026, 12, 25)
    assert year == 1990


def test_upcoming_birthdays_sorted_and_filtered():
    from types import SimpleNamespace

    today = dt.date(2026, 6, 20)
    members = [
        SimpleNamespace(id="a", name="가", birth_date="1990-06-27", birth_calendar="solar",
                        lunar_leap=False, death_date=None),
        SimpleNamespace(id="b", name="나", birth_date="1980-06-21", birth_calendar="solar",
                        lunar_leap=False, death_date=None),
        SimpleNamespace(id="c", name="고인", birth_date="1950-06-22", birth_calendar="solar",
                        lunar_leap=False, death_date="2010-01-01"),  # 제외
        SimpleNamespace(id="d", name="먼생일", birth_date="1970-12-31", birth_calendar="solar",
                        lunar_leap=False, death_date=None),  # within_days 밖
    ]
    res = upcoming_birthdays(members, today, within_days=30)
    names = [b.name for b in res]
    assert names == ["나", "가"]          # D-1, D-7 순; 고인·먼생일 제외
    assert res[0].days_until == 1
    assert res[0].age == 46
