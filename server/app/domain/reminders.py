"""다중 사전 리마인더(lead-time) 도메인 — 순수 함수로 lead-day 목록을 정규화·판정.

이벤트/생일에 여러 시점(예: D-90/D-30/D-7/D-1/당일)으로 사전 알림을 보낼 수 있게 한다.
시각 변환 없이 '날짜만' 다루며, 호출자가 사용자 로컬 날짜(today)와 도래일(next_date)을 준다.
"""
from __future__ import annotations

import datetime as dt

# 일정(events) 기본 사전 알림: D-1·당일
DEFAULT_EVENT_LEAD_DAYS: tuple[int, ...] = (1, 0)
# 생일 기본 사전 알림(기존 스케줄러 MILESTONES와 동일): D-30·D-7·당일
DEFAULT_BIRTHDAY_LEAD_DAYS: tuple[int, ...] = (30, 7, 0)

MAX_LEAD_DAY = 365  # 1년 전까지만 허용(과도한 값 방지)


def normalize_lead_days(
    raw: object,
    *,
    default: tuple[int, ...] = DEFAULT_EVENT_LEAD_DAYS,
) -> list[int]:
    """임의 입력을 정렬·중복제거된 lead-day 목록으로 정규화한다.

    - None → default 사용(회귀 방지: 미설정 일정은 기본값으로 동작)
    - 빈 리스트([]) → 알림 끔(빈 목록 반환)
    - 음수·범위초과·비정수는 제거
    - 큰 값부터 정렬(D-30, D-7, D-0 순)
    """
    if raw is None:
        return sorted(set(default), reverse=True)
    if not isinstance(raw, (list, tuple)):
        return sorted(set(default), reverse=True)

    out: set[int] = set()
    for v in raw:
        try:
            n = int(v)
        except (TypeError, ValueError):
            continue
        if 0 <= n <= MAX_LEAD_DAY:
            out.add(n)
    return sorted(out, reverse=True)


def due_leads_for(
    today: dt.date,
    next_date: dt.date,
    lead_days: list[int] | tuple[int, ...],
) -> list[int]:
    """오늘(today)이 도래일(next_date) 기준 어떤 lead-day에 해당하는지 반환한다.

    예: next_date=6/30, today=6/23 이고 lead_days=[7,1,0] → [7] (D-7 도래).
    여러 lead가 같은 날일 수는 없으므로 보통 0~1개를 반환한다.
    """
    gap = (next_date - today).days
    return [d for d in lead_days if d == gap]
