"""생일 계산 — 양력/음력 생일의 '다음 도래일'(양력)과 남은 일수를 구한다.

음력→양력 변환은 korean_lunar_calendar(한국천문연구원 데이터 기반)를 사용한다.
'날짜만' 항목이라 타임존은 호출자가 정한 today(사용자 로컬 날짜)만 받는다.
"""
import datetime as dt
from dataclasses import dataclass

from korean_lunar_calendar import KoreanLunarCalendar


@dataclass
class Birthday:
    member_id: str
    name: str
    birth_date: str | None       # 원본 저장값 (부분 날짜 가능)
    birth_calendar: str          # solar | lunar
    next_date: dt.date           # 다음 도래일 (양력)
    days_until: int
    age: int | None              # 다음 생일에 도달하는 만 나이 (출생연도 알 때)


def parse_md(birth_date: str | None) -> tuple[int | None, int, int] | None:
    """'YYYY-MM-DD' / 'YYYY-MM-DD'에서 (year|None, month, day) 추출. 월·일 없으면 None."""
    if not birth_date:
        return None
    parts = birth_date.strip().split("-")
    if len(parts) < 3:
        return None  # 생일 알림은 월·일이 모두 있어야 가능
    try:
        year = int(parts[0]) if parts[0] else None
        month, day = int(parts[1]), int(parts[2])
    except ValueError:
        return None
    if not (1 <= month <= 12 and 1 <= day <= 31):
        return None
    return year, month, day


def _safe_solar(year: int, month: int, day: int) -> dt.date | None:
    """양력 (year, month, day) → date. 2/29 같은 무효일은 하루 당겨 보정(2/28)."""
    try:
        return dt.date(year, month, day)
    except ValueError:
        if month == 2 and day == 29:
            return dt.date(year, 2, 28)
        return None


def _lunar_to_solar(year: int, month: int, day: int, leap: bool) -> dt.date | None:
    cal = KoreanLunarCalendar()
    try:
        cal.setLunarDate(year, month, day, leap)
        iso = cal.SolarIsoFormat()
    except Exception:
        return None
    if not iso or not iso[:4].isdigit():
        return None
    try:
        return dt.date.fromisoformat(iso[:10])
    except ValueError:
        return None


def next_solar_occurrence(month: int, day: int, today: dt.date) -> dt.date:
    for year in (today.year, today.year + 1):
        d = _safe_solar(year, month, day)
        if d is not None and d >= today:
            return d
    # 모두 실패(이론상 없음) → 내년 보정값
    return _safe_solar(today.year + 1, month, day) or dt.date(today.year + 1, month, min(day, 28))


def next_lunar_occurrence(month: int, day: int, leap: bool, today: dt.date) -> dt.date | None:
    """음력 (month, day)의 다음 양력 도래일. 윤달이 그해 없으면 평달로 폴백."""
    candidates: list[dt.date] = []
    for year in (today.year - 1, today.year, today.year + 1, today.year + 2):
        d = _lunar_to_solar(year, month, day, leap)
        if d is None and leap:
            d = _lunar_to_solar(year, month, day, False)
        if d is not None and d >= today:
            candidates.append(d)
    return min(candidates) if candidates else None


def compute_next(
    birth_date: str | None, birth_calendar: str, lunar_leap: bool, today: dt.date
) -> tuple[dt.date, int | None] | None:
    """(다음 도래일, 출생연도) 반환. 계산 불가면 None."""
    md = parse_md(birth_date)
    if md is None:
        return None
    year, month, day = md
    if birth_calendar == "lunar":
        nxt = next_lunar_occurrence(month, day, lunar_leap, today)
    else:
        nxt = next_solar_occurrence(month, day, today)
    if nxt is None:
        return None
    return nxt, year


def upcoming_birthdays(members, today: dt.date, within_days: int = 365) -> list[Birthday]:
    """가족 구성원 목록에서 within_days 이내 생일을 남은 일수 오름차순으로.

    members: birth_date/birth_calendar/lunar_leap/death_date 속성을 가진 객체들.
    사망자(death_date 있음)는 제외.
    """
    out: list[Birthday] = []
    for m in members:
        if getattr(m, "death_date", None):
            continue
        res = compute_next(
            m.birth_date, getattr(m, "birth_calendar", "solar") or "solar",
            bool(getattr(m, "lunar_leap", False)), today,
        )
        if res is None:
            continue
        next_date, birth_year = res
        days = (next_date - today).days
        if days < 0 or days > within_days:
            continue
        age = (next_date.year - birth_year) if birth_year else None
        out.append(
            Birthday(
                member_id=m.id, name=m.name, birth_date=m.birth_date,
                birth_calendar=getattr(m, "birth_calendar", "solar") or "solar",
                next_date=next_date, days_until=days, age=age,
            )
        )
    out.sort(key=lambda b: b.days_until)
    return out
