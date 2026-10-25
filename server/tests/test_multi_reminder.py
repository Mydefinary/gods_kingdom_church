"""다중 사전 리마인더 lead-day 정규화·판정 — 순수 도메인."""
import datetime as dt
from zoneinfo import ZoneInfo

from app.domain.reminders import (
    DEFAULT_BIRTHDAY_LEAD_DAYS,
    DEFAULT_EVENT_LEAD_DAYS,
    due_leads_for,
    normalize_lead_days,
)


# ---------- 순수 도메인 ----------

def test_normalize_lead_days_defaults_and_filtering():
    # None → 기본값(큰 값부터 정렬)
    assert normalize_lead_days(None) == sorted(set(DEFAULT_EVENT_LEAD_DAYS), reverse=True)
    # 빈 리스트 → 알림 끔
    assert normalize_lead_days([]) == []
    # 중복제거·정렬·범위 필터(음수·초과·비정수 제거)
    assert normalize_lead_days([7, 0, 7, 30, -3, 999, "x"]) == [30, 7, 0]
    # 문자열 숫자도 허용
    assert normalize_lead_days(["1", 0]) == [1, 0]
    # 커스텀 default
    assert normalize_lead_days(None, default=(3, 1)) == [3, 1]


def test_due_leads_for():
    today = dt.date(2026, 6, 27)
    nxt = dt.date(2026, 7, 4)  # D-7
    assert due_leads_for(today, nxt, [30, 7, 1, 0]) == [7]
    # 당일
    assert due_leads_for(today, today, [7, 0]) == [0]
    # 해당 없음
    assert due_leads_for(today, nxt, [30, 1, 0]) == []
