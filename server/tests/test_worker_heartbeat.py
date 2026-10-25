"""워커 heartbeat 헬퍼 단위 테스트 — beat() 후 키 존재 + TTL 설정 검증.

이 저장소 테스트 관례에 맞춰(pytest-asyncio 미설치) 동기 함수에서
asyncio 이벤트 루프로 코루틴을 실행한다.
"""
import asyncio

import fakeredis.aioredis

from app.worker.heartbeat import ALIVE_KEY, ALIVE_TTL, beat


def _run(coro):
    # asyncio.run(): 다른 async 테스트가 루프를 닫은 뒤에도 안전(Py3.13의
    # get_event_loop() "no current event loop" 회피).
    return asyncio.run(coro)


def test_beat_sets_key_with_ttl():
    redis = fakeredis.aioredis.FakeRedis(decode_responses=True)

    async def _check():
        await beat(redis)
        value = await redis.get(ALIVE_KEY)
        ttl = await redis.ttl(ALIVE_KEY)
        return value, ttl

    value, ttl = _run(_check())
    # 키가 존재하고
    assert value == "1"
    # TTL이 설정되어 있으며(만료됨) 기대 TTL 이하·양수다
    assert 0 < ttl <= ALIVE_TTL


def test_beat_refreshes_ttl():
    redis = fakeredis.aioredis.FakeRedis(decode_responses=True)

    async def _check():
        await beat(redis)
        # TTL 일부 소진을 흉내 — 5초로 줄였다가 beat가 다시 끌어올리는지 확인
        await redis.expire(ALIVE_KEY, 5)
        before = await redis.ttl(ALIVE_KEY)
        await beat(redis)
        after = await redis.ttl(ALIVE_KEY)
        return before, after

    before, after = _run(_check())
    assert before <= 5
    assert after > 5


def test_beat_swallows_errors():
    class Boom:
        async def set(self, *a, **k):
            raise RuntimeError("redis down")

    # 예외를 전파하지 않아야 한다(heartbeat 실패가 워커를 죽이면 안 됨)
    _run(beat(Boom()))
