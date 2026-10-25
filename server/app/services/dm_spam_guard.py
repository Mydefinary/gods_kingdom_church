"""IMP-33 — DM(대화) 요청 스팸 가드 (휴리스틱 + 레이트리밋, LLM 미사용).

목적: 한 사용자가 짧은 시간에 다수의 DM(대화) 요청을 쏟아내는(폭주/무차별 팬아웃)
스팸 패턴을 서버측에서 막는다. 정상 사용자 오탐 최소가 최우선이라 임계는 넉넉히 둔다.

설계:
  - Redis 슬라이딩 윈도우(ZSET, 타임스탬프 score)로 '신규 DM 요청'만 카운트.
    * 즉시 연결(allow_all_dm)·기존 대화·차단 무시·중복 pending 멱등 반환은
      '신규 요청 생성'이 아니므로 카운트하지 않는다(정상 흐름 보호).
  - 두 가지 판정:
    1) 레이트리밋: 분당 / 시간당 신규 요청 수 상한 초과 → 거절.
    2) 팬아웃 버스트: 짧은 창에서 '서로 다른 수신자' 수 상한 초과 → 거절(스팸 무차별).
  - 확장지점: is_spam_request(...)가 단일 판정 함수. 향후 AI 분류/intro 점수화를
    여기에 끼워 넣을 수 있도록 분리. 현재는 휴리스틱 신호만 사용.

Redis가 없거나(테스트 외 장애) 가드 비활성이면 항상 통과(fail-open) — 가용성 우선.
"""
from __future__ import annotations

import time
from dataclasses import dataclass

from app.config import Settings

# Redis 키 접두사 — 사용자별 신규 DM 요청 이력(ZSET: member=고유토큰, score=epoch초).
_RATE_KEY = "dmguard:rate:{user_id}"        # 레이트리밋용(시간당 창 = 가장 큰 창)
_FANOUT_KEY = "dmguard:fanout:{user_id}"    # 팬아웃용(수신자 집합, member=target_id)


@dataclass
class GuardDecision:
    """가드 판정 결과. allowed=False면 reason에 사유(레이트/팬아웃)."""

    allowed: bool
    reason: str | None = None


async def is_spam_request(
    redis,
    settings: Settings,
    requester_id: str,
    target_id: str,
    *,
    intro: str | None = None,
    now: float | None = None,
) -> GuardDecision:
    """신규 DM 요청 1건에 대한 스팸 판정(확장지점).

    호출 시점: 실제로 '신규 pending 요청을 만들기 직전'에만 호출해야 한다.
    (즉시연결/기존대화/차단/중복pending은 호출하지 않음 → 정상 사용자 카운트 오염 방지.)

    반환 GuardDecision.allowed=False면 호출자는 요청을 만들지 말고 부드럽게 거절한다.
    redis가 None이거나 가드 비활성이면 항상 allowed=True(fail-open).
    intro는 향후 점수화 신호용으로 받아두되 현재는 미사용(TODO).
    """
    if not getattr(settings, "dm_guard_enabled", True) or redis is None:
        return GuardDecision(allowed=True)

    ts = time.time() if now is None else now
    per_minute = max(0, int(getattr(settings, "dm_guard_per_minute", 0)))
    per_hour = max(0, int(getattr(settings, "dm_guard_per_hour", 0)))
    fanout_window = max(1, int(getattr(settings, "dm_guard_fanout_window_sec", 60)))
    fanout_distinct = max(0, int(getattr(settings, "dm_guard_fanout_distinct", 0)))

    rate_key = _RATE_KEY.format(user_id=requester_id)
    fanout_key = _FANOUT_KEY.format(user_id=requester_id)

    # 가장 큰 창(시간당) 기준으로 오래된 이력 정리 — ZSET이 무한 성장하지 않게.
    hour_cutoff = ts - 3600
    try:
        await redis.zremrangebyscore(rate_key, 0, hour_cutoff)

        # 레이트리밋 판정(현재 요청은 아직 미기록 → count는 '이전' 요청 수).
        if per_hour > 0:
            hour_count = await redis.zcount(rate_key, hour_cutoff, ts)
            if hour_count >= per_hour:
                return GuardDecision(allowed=False, reason="rate_hour")
        if per_minute > 0:
            minute_count = await redis.zcount(rate_key, ts - 60, ts)
            if minute_count >= per_minute:
                return GuardDecision(allowed=False, reason="rate_minute")

        # 팬아웃 버스트: 짧은 창에서 서로 다른 수신자 수.
        if fanout_distinct > 0:
            fan_cutoff = ts - fanout_window
            await redis.zremrangebyscore(fanout_key, 0, fan_cutoff)
            # 현재 수신자가 창 내에 이미 있으면 distinct에 새로 더해지지 않는다.
            existing = await redis.zscore(fanout_key, target_id)
            distinct = await redis.zcard(fanout_key)
            if existing is None and distinct >= fanout_distinct:
                return GuardDecision(allowed=False, reason="fanout_burst")
    except Exception:
        # Redis 장애 등 — 가용성 우선으로 통과(fail-open).
        return GuardDecision(allowed=True)

    return GuardDecision(allowed=True)


async def record_request(
    redis,
    settings: Settings,
    requester_id: str,
    target_id: str,
    *,
    now: float | None = None,
) -> None:
    """신규 DM 요청 1건을 이력에 기록(판정 통과 후 실제 생성 시 호출).

    레이트(ZSET)·팬아웃(ZSET) 양쪽에 기록하고 TTL을 갱신해 자동 만료시킨다.
    fail-open: redis None/비활성/장애면 조용히 무시.
    """
    if not getattr(settings, "dm_guard_enabled", True) or redis is None:
        return

    ts = time.time() if now is None else now
    rate_key = _RATE_KEY.format(user_id=requester_id)
    fanout_key = _FANOUT_KEY.format(user_id=requester_id)
    fanout_window = max(1, int(getattr(settings, "dm_guard_fanout_window_sec", 60)))
    try:
        # 레이트: 고유 member(타임스탬프+target)로 같은 초 다건도 누락 없이 기록.
        member = f"{ts:.6f}:{target_id}"
        await redis.zadd(rate_key, {member: ts})
        await redis.expire(rate_key, 3600 + 60)
        # 팬아웃: 수신자별 최근 요청 시각(member=target_id, score=ts) — 재요청 시 갱신.
        await redis.zadd(fanout_key, {target_id: ts})
        await redis.expire(fanout_key, fanout_window + 5)
    except Exception:
        return
