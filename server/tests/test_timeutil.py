"""시각 문자열 유틸(HH:MM 파싱·정규화) — 기도 알림 시각에 사용."""
import datetime as dt
from zoneinfo import ZoneInfo

from app.domain.timeutil import normalize_times, parse_hhmm


# ---------- 시각 유틸 ----------

def test_parse_and_normalize_times():
    assert parse_hhmm("08:00") == dt.time(8, 0)
    assert parse_hhmm("8시") == dt.time(8, 0)
    assert parse_hhmm("25:00") is None
    assert parse_hhmm("xx") is None
    assert normalize_times(["8:00", "20:00", "08:00", "나쁨", "8시"]) == ["08:00", "20:00"]
