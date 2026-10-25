"""할일·일정 도메인 — 반복 규칙(repeat) 판정·다음 발생 계산.

순수 함수로 작성해 단위 테스트 가능하게.
시각은 항상 UTC로 저장되며, 이 모듈은 사용자 타임존(tz)로 변환 후 판정한다.
"""
import datetime as dt
from zoneinfo import ZoneInfo

VALID_REPEATS = {"none", "daily", "weekly", "monthly", "yearly"}


def _ensure_utc(d: dt.datetime) -> dt.datetime:
    """SQLite가 naive datetime을 반환할 경우 UTC로 가정해 aware datetime으로 변환."""
    if d.tzinfo is None:
        return d.replace(tzinfo=dt.timezone.utc)
    return d


def occurs_on(
    start_at_utc: dt.datetime,
    repeat: str,
    target_date_local: dt.date,
    tz: ZoneInfo,
) -> bool:
    """start_at_utc(UTC)의 일정이 target_date_local(사용자 로컬 날짜)에 발생하는지 판정.

    - none: start를 로컬로 변환한 날짜 == target_date_local
    - daily: start 로컬 날짜 <= target_date_local
    - weekly: start 로컬 날짜 <= target이고 요일이 같음
    - monthly: start 로컬 날짜 <= target이고 day(일)가 같음 (2/29 등 무효일은 관대하게 처리)
    - yearly: start 로컬 날짜 <= target이고 month·day가 같음 (2/29는 평년엔 2/28로 관대 처리)
    """
    start_local = _ensure_utc(start_at_utc).astimezone(tz)
    start_date = start_local.date()

    if repeat == "none":
        return start_date == target_date_local

    if target_date_local < start_date:
        return False

    if repeat == "daily":
        return True

    if repeat == "weekly":
        return start_date.weekday() == target_date_local.weekday()

    if repeat == "monthly":
        # 2월 등 일수가 짧은 달: start day가 target 달의 마지막 날보다 크면 마지막 날에 발생
        try:
            target_same_day = target_date_local.replace(day=start_date.day)
        except ValueError:
            # 예: start.day=31, target 달에 31일 없음 → 발생 안 함
            return False
        return target_same_day == target_date_local

    if repeat == "yearly":
        # 2/29생 → 평년엔 2/28에 발생
        try:
            candidate = target_date_local.replace(month=start_date.month, day=start_date.day)
        except ValueError:
            # 2/29 → 2/28 관대 처리
            try:
                candidate = target_date_local.replace(month=start_date.month, day=start_date.day - 1)
            except ValueError:
                return False
        return candidate == target_date_local

    return False


def next_occurrence(
    start_at_utc: dt.datetime,
    repeat: str,
    now_local: dt.datetime,
    tz: ZoneInfo,
) -> dt.datetime | None:
    """now_local(aware) 이후 가장 이른 발생 로컬 datetime을 반환.

    none이면 start_local >= now_local일 때만 start_local 반환.
    반복형은 시각(time)은 start의 시각을 유지하고 날짜만 전진.
    """
    start_local = _ensure_utc(start_at_utc).astimezone(tz)
    start_time = start_local.time()
    today_local = now_local.date()

    if repeat == "none":
        if start_local >= now_local:
            return start_local
        return None

    # 오늘부터 시작해서 발생일 탐색 (최대 400일 앞으로)
    # daily는 즉시 계산, weekly/monthly/yearly는 선형 탐색
    if repeat == "daily":
        candidate_date = today_local
        candidate = dt.datetime.combine(candidate_date, start_time, tzinfo=tz)
        if candidate < now_local:
            candidate_date = today_local + dt.timedelta(days=1)
        return dt.datetime.combine(candidate_date, start_time, tzinfo=tz)

    if repeat == "weekly":
        start_date = start_local.date()
        if start_date > today_local:
            # start 이전이면 start 자체가 첫 발생
            candidate = start_local
            if candidate >= now_local:
                return candidate
        # 이번 주 같은 요일 찾기
        days_ahead = (start_local.weekday() - today_local.weekday()) % 7
        candidate_date = today_local + dt.timedelta(days=days_ahead)
        candidate = dt.datetime.combine(candidate_date, start_time, tzinfo=tz)
        if candidate < now_local or candidate_date < start_date:
            candidate_date += dt.timedelta(weeks=1)
        candidate = dt.datetime.combine(candidate_date, start_time, tzinfo=tz)
        return candidate

    # monthly, yearly: 선형 탐색
    for delta in range(400):
        check_date = today_local + dt.timedelta(days=delta)
        if occurs_on(start_at_utc, repeat, check_date, tz):
            candidate = dt.datetime.combine(check_date, start_time, tzinfo=tz)
            if candidate >= now_local:
                return candidate
    return None
