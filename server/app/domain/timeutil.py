"""시각 문자열 유틸 — 복약 알림의 "HH:MM" 정규화/파싱."""
import datetime as dt


def parse_hhmm(value: str) -> dt.time | None:
    value = (value or "").strip()
    # "8시", "오전 8시" 같은 표현은 호출 전에 LLM이 "08:00"으로 변환하도록 유도. 여기선 HH:MM만.
    if value.endswith("시") and value[:-1].strip().isdigit():
        value = f"{int(value[:-1].strip()):02d}:00"
    parts = value.split(":")
    if len(parts) != 2 or not (parts[0].isdigit() and parts[1].isdigit()):
        return None
    h, m = int(parts[0]), int(parts[1])
    if not (0 <= h <= 23 and 0 <= m <= 59):
        return None
    return dt.time(hour=h, minute=m)


def normalize_times(values) -> list[str]:
    """입력 시각 목록을 'HH:MM' 정렬·중복제거된 유효 목록으로."""
    out: set[str] = set()
    for v in values or []:
        t = parse_hhmm(str(v))
        if t is not None:
            out.add(f"{t.hour:02d}:{t.minute:02d}")
    return sorted(out)
