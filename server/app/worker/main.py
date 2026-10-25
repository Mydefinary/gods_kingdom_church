"""워커: Redis Streams(ai:jobs) 소비 → LLM 봇 응답 생성 → 팬아웃. 같은 프로세스에서 스케줄러 구동.

실행: python -m app.worker.main

세바스찬 워커에서 비서 라우팅·MCP 허브·그룹 결제 게이팅·자가학습 메모리를 제거했다.
작업 큐 처리(at-least-once, xautoclaim 회수, job lease, 동시 처리 상한, heartbeat)는 그대로다.
"""
import asyncio
import datetime as dt
import logging
import os
import socket

import redis.asyncio as aioredis
from sqlalchemy import select

from app.agent.llm import (
    build_clients,
    light_model_for,
    model_for,
    provider_configured,
    resolve_provider,
)
from app.agent.loop import run_agent, stream_intro
from app.agent.summary import maybe_update_summary
from app.config import get_settings
from app.db import SessionLocal
from app.models import AiJob, Conversation, ConversationMember, Message, User, new_ulid
from app.services.bot import get_bot_user
from app.services.messages import get_member_ids, send_message
from app.worker.heartbeat import beat as worker_beat
from app.ws.fanout import publish_to_users
from app.ws.protocol import envelope

logger = logging.getLogger(__name__)
# 같은 호스트에 워커 2개를 띄워도 컨슈머 이름이 충돌하지 않도록 pid suffix를 붙인다.
CONSUMER = f"worker-{socket.gethostname()}-{os.getpid()}"
# pending 회수 기준(기본 5분). 로컬 LLM은 .env WORKER_STALE_MS / WORKER_LEASE_TTL로 늘린다.
STALE_MS = 300_000
# job별 Redis lease TTL(초). 가장 긴 job 시간보다 길게 둘 것.
LEASE_TTL = 600
# 동시 처리 상한. 로컬 LLM(Ollama)은 1 권장(Settings.worker_concurrency 기본 1).
CONCURRENCY = 1


def _load_tuning(settings) -> None:
    """Settings(.env + 프로세스 env)에서 워커 튜닝값을 읽어 모듈 전역에 반영(하한 유지)."""
    global STALE_MS, LEASE_TTL, CONCURRENCY
    STALE_MS = max(60_000, int(settings.worker_stale_ms))
    LEASE_TTL = max(60, int(settings.worker_lease_ttl))
    CONCURRENCY = max(1, int(settings.worker_concurrency))


# 동시 상한 대기 중에도 heartbeat를 유지하기 위한 최대 대기 간격(초).
_CAPACITY_WAIT_SEC = 2.0


def lease_key(job_id: str) -> str:
    return f"ai:job:lease:{job_id}"


NOT_CONFIGURED_MESSAGE = (
    "AI 기능이 아직 설정되지 않았어요. 운영자가 로컬 모델 또는 API 키를 설정하면 도와드릴 수 있어요."
)
ERROR_MESSAGE = "죄송해요, 처리 중 문제가 생겼어요. 잠시 후 다시 시도해 주세요."

PROVIDER_LABEL = {"ollama": "로컬 모델(Gemma)", "anthropic": "Claude"}
_SWITCH_COMMANDS = {
    "@ollama": "ollama", "/ollama": "ollama", "@gemma": "ollama", "/gemma": "ollama",
    "@claude": "anthropic", "/claude": "anthropic",
}


def parse_provider_command(text: str | None) -> str | None:
    """전환 명령(@ollama/@claude 등)이면 제공자명, 아니면 None."""
    return _SWITCH_COMMANDS.get((text or "").strip().lower())


async def _bot_status(redis, conversation_id: str, member_ids: list[str], state: str) -> None:
    await publish_to_users(
        redis, member_ids,
        envelope("bot.status", conversation_id,
                 {"conversation_id": conversation_id, "state": state}),
    )


async def _conversation_bot(session, settings, conversation_id: str, target_bot_id: str | None):
    """대화의 봇 멤버(멘션 대상 우선), 없으면 도우미 봇."""
    bot_users = (
        await session.execute(
            select(User)
            .join(ConversationMember, ConversationMember.user_id == User.id)
            .where(
                ConversationMember.conversation_id == conversation_id,
                User.is_bot.is_(True),
            )
        )
    ).scalars().all()
    if target_bot_id and bot_users:
        targeted = next((b for b in bot_users if b.id == target_bot_id), None)
        if targeted is not None:
            return targeted
    if bot_users:
        return bot_users[0]
    return await get_bot_user(session, settings)


async def _notify_job_failure(session, redis, settings, fields: dict) -> None:
    """handle_job이 에이전트 루프 밖에서 죽었을 때 사용자 무한 대기를 방지(전부 격리)."""
    try:
        conversation_id = fields.get("conversation_id")
        if not conversation_id:
            return
        member_ids = await get_member_ids(session, conversation_id)
        assistant_bot = await _conversation_bot(session, settings, conversation_id, None)
        human_ids = [m for m in member_ids if m != assistant_bot.id]
        await send_message(
            session, redis, settings,
            conversation_id=conversation_id,
            sender=assistant_bot,
            content={"type": "text", "text": ERROR_MESSAGE},
            reply_to=fields.get("message_id"),
        )
        await _bot_status(redis, conversation_id, human_ids, "done")
    except Exception:
        logger.warning("job failure notify failed", exc_info=True)


class _Streamer:
    """실스트리밍 텍스트 델타를 bot.stream_* 이벤트로 중계 (첫 델타에서 stream_start)."""

    def __init__(self, redis, conversation_id: str, member_ids: list[str]):
        self._redis = redis
        self._conversation_id = conversation_id
        self._member_ids = member_ids
        self.stream_id: str | None = None
        self._seq = 0

    async def on_delta(self, delta: str) -> None:
        if not delta:
            return
        if self.stream_id is None:
            self.stream_id = f"stm_{new_ulid()}"
            await publish_to_users(
                self._redis, self._member_ids,
                envelope("bot.stream_start", self._conversation_id,
                         {"conversation_id": self._conversation_id, "stream_id": self.stream_id}),
            )
        self._seq += 1
        await publish_to_users(
            self._redis, self._member_ids,
            envelope("bot.stream_chunk", self._conversation_id,
                     {"stream_id": self.stream_id, "seq": self._seq, "delta": delta}),
        )


async def _finish_job(session, job) -> None:
    job.status = "done"
    job.done_at = dt.datetime.now(dt.timezone.utc)
    await session.commit()


async def handle_job(session, redis, settings, fields: dict, clients: dict) -> None:
    job = await session.get(AiJob, fields["job_id"])
    if job is None or job.status in ("done", "error"):
        return
    job.status = "running"
    await session.commit()

    conversation_id = fields["conversation_id"]
    trigger = await session.get(Message, fields["message_id"])
    conv = await session.get(Conversation, conversation_id)
    member_ids = await get_member_ids(session, conversation_id)
    assistant_bot = await _conversation_bot(
        session, settings, conversation_id, fields.get("target_bot_id")
    )
    human_ids = [m for m in member_ids if m != assistant_bot.id]

    # 제공자 전환 명령(@ollama/@claude) — LLM 호출 없이 대화 설정만 바꾸고 확인
    requested = parse_provider_command(trigger.content.get("text") if trigger else None)
    if requested is not None and conv is not None:
        if not provider_configured(settings, requested):
            text = f"{PROVIDER_LABEL[requested]}는 아직 설정되지 않았어요. 운영자에게 문의해 주세요."
        else:
            conv.bot_provider = requested
            await session.commit()
            text = f"이제 이 대화는 {PROVIDER_LABEL[requested]}로 답할게요."
        await _bot_status(redis, conversation_id, human_ids, "done")
        await send_message(
            session, redis, settings, conversation_id=conversation_id,
            sender=assistant_bot, content={"type": "text", "text": text},
            reply_to=fields["message_id"],
        )
        await _finish_job(session, job)
        return

    await _bot_status(redis, conversation_id, human_ids, "thinking")
    provider, client = resolve_provider(settings, clients, conv=conv)

    stream_id = None
    if client is None or trigger is None:
        content = {"type": "text", "text": NOT_CONFIGURED_MESSAGE}
    else:
        streamer = _Streamer(redis, conversation_id, human_ids)
        try:
            result = await run_agent(
                session, settings, client,
                job_id=job.id, user_id=fields["user_id"], trigger=trigger,
                stream_cb=streamer.on_delta,
                model=model_for(settings, provider),
                provider=provider,
            )
            content = result.content
            stream_id = streamer.stream_id or await stream_intro(
                redis, conversation_id, human_ids, result.intro_text
            )
        except Exception:
            logger.exception("agent loop failed for job %s", job.id)
            content = {"type": "text", "text": ERROR_MESSAGE}
            stream_id = streamer.stream_id

    msg, _ = await send_message(
        session, redis, settings,
        conversation_id=conversation_id,
        sender=assistant_bot,
        content=content,
        reply_to=fields["message_id"],
    )
    if stream_id:
        await publish_to_users(
            redis, human_ids,
            envelope("bot.stream_end", conversation_id,
                     {"stream_id": stream_id, "message_id": msg.id}),
        )
    await _bot_status(redis, conversation_id, human_ids, "done")
    await _finish_job(session, job)

    # 봇 응답 후 롤링 요약 갱신 (실패해도 본 응답 흐름에 영향 없음)
    if client is not None:
        try:
            await maybe_update_summary(
                session, settings, client, light_model_for(settings, provider), conversation_id,
            )
        except Exception:
            logger.warning("maybe_update_summary failed", exc_info=True)


async def _record_job_error(job_id: str) -> None:
    """예외로 실패한 job에 error 상태를 기록(무한 재시도 방지). 실패해도 무시."""
    try:
        async with SessionLocal() as session:
            job = await session.get(AiJob, job_id)
            if job is not None and job.status != "done":
                job.status = "error"
                job.error = "worker exception (see logs)"
                await session.commit()
    except Exception:
        logger.exception("job %s error-status write 실패", job_id)


async def _process_entry(
    redis, settings, clients, stream, group, entry_id, fields
) -> None:
    """단일 스트림 엔트리를 처리(독립 태스크). 어떤 예외도 밖으로 새지 않게 격리한다.

    - lease 가드: `SET ai:job:lease:{job_id} <consumer> NX EX` 로 처리권을 선점.
      이미 lease가 있으면(다른 워커가 처리 중) 스킵 — ack하지 않아 lease 만료 후 재회수 가능.
    - 각 job은 **독립 SessionLocal() 세션**으로 실행(동시화해도 세션 공유 금지).
    - 처리(성공/에러 기록)가 끝난 뒤 job별로 lease 해제(best-effort) + xack.
    """
    job_id = fields.get("job_id", "")

    # lease 선점 — 실패(이미 존재)면 다른 워커가 처리 중이므로 이 job은 건드리지 않는다.
    try:
        acquired = await redis.set(lease_key(job_id), CONSUMER, nx=True, ex=LEASE_TTL)
    except Exception:
        # lease 조회 자체가 실패하면 job 유실보다 진행이 낫다(fail-open). ack는 정상 경로에서.
        logger.warning("job %s lease 획득 실패 — 가드 없이 진행", job_id, exc_info=True)
        acquired = True
    if not acquired:
        logger.info("job %s lease 선점됨 — 다른 워커가 처리 중, 스킵", job_id)
        return

    try:
        # 독립 세션으로 job 처리
        async with SessionLocal() as session:
            await handle_job(session, redis, settings, fields, clients)
    except Exception:
        logger.exception("job %s 처리 실패", entry_id)
        await _record_job_error(job_id)
        # BL-70: 에이전트 루프 밖 실패 → 사용자 안내 + 봇 상태 복구(전부 격리)
        try:
            async with SessionLocal() as session:
                await _notify_job_failure(session, redis, settings, fields)
        except Exception:
            logger.warning("job failure notify failed", exc_info=True)
    finally:
        # lease 해제(성공/실패 공통, best-effort) 후 job별 ack
        try:
            await redis.delete(lease_key(job_id))
        except Exception:
            pass
        try:
            await redis.xack(stream, group, entry_id)
        except Exception:
            logger.exception("job %s ack 실패", entry_id)


def _reap(inflight: set) -> set:
    """완료된 태스크를 걷어내고 살아 있는 태스크 집합을 반환.

    _process_entry가 모든 예외를 삼키므로 태스크가 raise하는 일은 없지만,
    방어적으로 exception()을 확인해 'task exception never retrieved' 경고를 막는다.
    """
    live = set()
    for t in inflight:
        if t.done():
            exc = t.exception()
            if exc is not None:
                logger.error("worker 태스크가 예외로 종료", exc_info=exc)
        else:
            live.add(t)
    return live


async def _read_entries(redis, stream, group, count):
    """죽은 컨슈머의 pending 회수 → 없으면 신규 엔트리 읽기. 최대 count개."""
    if count <= 0:
        return []
    try:
        claimed = await redis.xautoclaim(
            stream, group, CONSUMER, min_idle_time=STALE_MS, count=count
        )
        entries = claimed[1] if claimed else []
    except aioredis.ResponseError:
        entries = []
    if entries:
        return entries
    try:
        resp = await redis.xreadgroup(group, CONSUMER, {stream: ">"}, count=count, block=2000)
    except aioredis.TimeoutError:
        return []
    return resp[0][1] if resp else []


async def _consume_loop(
    redis, settings, clients, *, concurrency=None, stop_event=None
) -> None:
    """소비 루프: 최대 `concurrency`개 job을 asyncio 태스크로 동시 처리.

    - in-flight가 상한에 도달하면 자리가 날 때까지 대기(그동안에도 heartbeat 유지).
    - 남은 자리(capacity)만큼만 읽어 상한을 넘기지 않는다.
    - `stop_event`는 테스트/우아한 종료용(운영 루프는 None → 무한).
    """
    stream, group = settings.ai_jobs_stream, settings.ai_jobs_group
    if concurrency is None:
        concurrency = CONCURRENCY
    inflight: set = set()
    try:
        while stop_event is None or not stop_event.is_set():
            # liveness heartbeat (실패해도 무시)
            await worker_beat(redis, settings)
            inflight = _reap(inflight)

            # 동시 상한 도달 시 자리가 날 때까지 대기(대기 중에도 heartbeat)
            while len(inflight) >= concurrency:
                if stop_event is not None and stop_event.is_set():
                    break
                _, pending = await asyncio.wait(
                    inflight, timeout=_CAPACITY_WAIT_SEC, return_when=asyncio.FIRST_COMPLETED
                )
                inflight = _reap(set(pending) | {t for t in inflight if t.done()})
                await worker_beat(redis, settings)

            if stop_event is not None and stop_event.is_set():
                break

            capacity = concurrency - len(inflight)
            entries = await _read_entries(redis, stream, group, capacity)
            for entry_id, fields in entries:
                inflight.add(
                    asyncio.create_task(
                        _process_entry(
                            redis, settings, clients, stream, group, entry_id, fields
                        )
                    )
                )
    finally:
        # 종료 시 남은 in-flight 태스크를 마저 기다린다(우아한 드레인).
        if inflight:
            await asyncio.gather(*inflight, return_exceptions=True)


async def run() -> None:
    settings = get_settings()
    _load_tuning(settings)
    # socket_timeout은 블로킹 XREADGROUP(block=2s)보다 길어야 한다
    redis = aioredis.from_url(settings.redis_url, decode_responses=True, socket_timeout=30)
    clients = build_clients(settings)
    if clients:
        logger.info("LLM 프로바이더 활성: %s", ", ".join(clients.keys()))
    else:
        logger.warning("LLM 미설정(Ollama·Claude 모두 없음) — 안내 메시지로만 응답")

    stream, group = settings.ai_jobs_stream, settings.ai_jobs_group
    try:
        await redis.xgroup_create(stream, group, id="0", mkstream=True)
    except aioredis.ResponseError as e:
        if "BUSYGROUP" not in str(e):
            raise

    # 능동 알림 스케줄러(교인 생일·기도 알림)를 같은 프로세스에서 백그라운드로 구동
    from app.worker.scheduler import run_scheduler

    asyncio.create_task(run_scheduler(redis, settings))

    logger.info("worker %s consuming %s (concurrency=%d)", CONSUMER, stream, CONCURRENCY)
    await _consume_loop(redis, settings, clients)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    asyncio.run(run())
