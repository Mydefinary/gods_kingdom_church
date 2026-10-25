"""워커 동시 처리 + 이중 실행 가드(BL-61/BL-62) 단위 테스트.

이 저장소 관례(pytest-asyncio 미설치)에 맞춰 동기 함수에서 asyncio.run으로
코루틴을 실행한다. handle_job은 모듈 전역을 monkeypatch로 대체해 DB/LLM 없이
디스패치·lease·동시성 경계만 검증한다.
"""
import asyncio

import fakeredis.aioredis

import app.worker.main as m
from app.config import get_settings


def _run(coro):
    return asyncio.run(coro)


def _fields(job_id: str) -> dict:
    return {
        "job_id": job_id,
        "conversation_id": "c1",
        "message_id": "msg1",
        "user_id": "u1",
    }


# ---------- ① lease 선점 시 스킵 ----------

def test_lease_held_skips_job(monkeypatch):
    calls = []

    async def fake_handle_job(session, redis, settings, fields, clients):
        calls.append(fields["job_id"])

    monkeypatch.setattr(m, "handle_job", fake_handle_job)

    async def _go():
        redis = fakeredis.aioredis.FakeRedis(decode_responses=True)
        # 다른 워커가 이미 lease를 쥐고 있는 상황을 흉내
        await redis.set(m.lease_key("job1"), "other-worker", nx=True, ex=600)
        await m._process_entry(
            redis, get_settings(), {}, "ai:jobs", "workers", "e1", _fields("job1")
        )
        # 남의 lease는 지워지면 안 된다
        return await redis.get(m.lease_key("job1"))

    holder = _run(_go())
    assert calls == []  # handle_job 미호출 = 스킵됨
    assert holder == "other-worker"  # 남의 lease 보존


# ---------- ② lease 없으면 정상 처리 + lease 해제 + ack ----------

def test_no_lease_processes_and_releases(monkeypatch):
    calls = []

    async def fake_handle_job(session, redis, settings, fields, clients):
        calls.append(fields["job_id"])

    monkeypatch.setattr(m, "handle_job", fake_handle_job)

    async def _go():
        redis = fakeredis.aioredis.FakeRedis(decode_responses=True)
        await m._process_entry(
            redis, get_settings(), {}, "ai:jobs", "workers", "e1", _fields("job2")
        )
        return await redis.get(m.lease_key("job2"))

    remaining = _run(_go())
    assert calls == ["job2"]  # 정상 처리됨
    assert remaining is None  # 완료 후 lease 해제됨


# ---------- ③ 동시 상한 준수 ----------

def test_concurrency_cap_respected(monkeypatch):
    state = {"current": 0, "max": 0}
    release = None  # 이벤트는 루프 안에서 생성(이벤트 루프 바인딩)

    async def _go():
        nonlocal release
        release = asyncio.Event()

        async def fake_handle_job(session, redis, settings, fields, clients):
            state["current"] += 1
            state["max"] = max(state["max"], state["current"])
            await release.wait()
            state["current"] -= 1

        monkeypatch.setattr(m, "handle_job", fake_handle_job)

        redis = fakeredis.aioredis.FakeRedis(decode_responses=True)
        settings = get_settings()
        stream, group = settings.ai_jobs_stream, settings.ai_jobs_group
        await redis.xgroup_create(stream, group, id="0", mkstream=True)
        # 상한(2)보다 많은 6개 job을 적재
        for i in range(6):
            await redis.xadd(stream, {**_fields(f"job{i}"), "job_id": f"job{i}"})

        stop = asyncio.Event()
        loop_task = asyncio.create_task(
            m._consume_loop(redis, settings, {}, concurrency=2, stop_event=stop)
        )
        # 디스패치가 상한에 도달할 시간을 준다
        await asyncio.sleep(0.3)
        peak = state["max"]
        # 태스크 해제 → 루프 종료 → 드레인
        release.set()
        stop.set()
        await asyncio.wait_for(loop_task, timeout=10)
        return peak

    peak = _run(_go())
    assert peak == 2  # 동시에 2개까지만 실행(상한 준수)


# ---------- ④ 개별 job 예외가 다른 job을 막지 않음 ----------

def test_one_job_exception_does_not_block_others(monkeypatch):
    processed = []

    async def fake_handle_job(session, redis, settings, fields, clients):
        if fields["job_id"] == "bad":
            raise RuntimeError("boom")
        processed.append(fields["job_id"])

    monkeypatch.setattr(m, "handle_job", fake_handle_job)

    async def _go():
        redis = fakeredis.aioredis.FakeRedis(decode_responses=True)
        settings = get_settings()
        # 실패 job과 성공 job을 동시에 디스패치
        await asyncio.gather(
            m._process_entry(redis, settings, {}, "ai:jobs", "workers", "e1", _fields("bad")),
            m._process_entry(redis, settings, {}, "ai:jobs", "workers", "e2", _fields("good")),
        )
        # 실패 job도 lease가 해제되어야 한다(재시도 가능)
        return await redis.get(m.lease_key("bad"))

    bad_lease = _run(_go())
    # 예외가 _process_entry 밖으로 새지 않아 gather가 정상 완료 → 성공 job 처리됨
    assert processed == ["good"]
    assert bad_lease is None  # 실패해도 lease 해제


# ---------- ⑤ .env(Settings) 기반 튜닝 ----------

def test_load_tuning_from_settings(monkeypatch):
    from app.config import Settings

    monkeypatch.setattr(m, "STALE_MS", m.STALE_MS)
    monkeypatch.setattr(m, "LEASE_TTL", m.LEASE_TTL)
    monkeypatch.setattr(m, "CONCURRENCY", m.CONCURRENCY)
    m._load_tuning(Settings(worker_concurrency=1, worker_lease_ttl=2100))
    assert m.CONCURRENCY == 1 and m.LEASE_TTL == 2100 and m.STALE_MS == 300_000
    # 하한 유지
    m._load_tuning(Settings(worker_concurrency=0, worker_lease_ttl=10, worker_stale_ms=1))
    assert m.CONCURRENCY == 1 and m.LEASE_TTL == 60 and m.STALE_MS == 60_000
