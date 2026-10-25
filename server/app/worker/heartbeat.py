"""워커 liveness heartbeat.

워커 소비 루프가 매 폴 사이클마다 `beat()`를 호출해 Redis에
`church:worker:alive` 키를 짧은 TTL로 갱신한다. 워커가 살아 있으면 키가
유지되고, 프로세스가 죽으면 TTL 내(기본 90초)에 키가 만료된다.
watchdog(infra/autostart/watchdog.ps1)이 이 키 부재를 보고 워커를 재기동한다.

heartbeat 실패는 의도적으로 무시한다 — 모니터링용 보조 신호일 뿐,
이 때문에 워커 본 동작을 멈추거나 죽여서는 안 된다.
"""
import logging

logger = logging.getLogger(__name__)

ALIVE_KEY = "church:worker:alive"
ALIVE_TTL = 90  # seconds


async def beat(redis, settings=None) -> None:
    """워커 liveness 키를 TTL과 함께 갱신한다. 실패해도 예외를 전파하지 않는다."""
    try:
        await redis.set(ALIVE_KEY, "1", ex=ALIVE_TTL)
    except Exception:
        # heartbeat 실패는 워커를 멈추지 않는다(보조 신호일 뿐).
        logger.debug("worker heartbeat failed", exc_info=True)
