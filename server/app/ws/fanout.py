"""Redis pub/sub 기반 팬아웃.

api 프로세스가 여러 개여도 동작하도록 전송은 항상 Redis를 거친다:
publish("user:{id}") → 각 프로세스의 reader 태스크 → 해당 유저의 로컬 WS 커넥션.
"""
import asyncio
import contextlib
import json
import logging
from typing import Any

from fastapi import WebSocket

logger = logging.getLogger(__name__)


def user_channel(user_id: str) -> str:
    return f"user:{user_id}"


async def publish_to_users(redis, user_ids: list[str], event: dict[str, Any]) -> None:
    data = json.dumps(event, ensure_ascii=False)
    for uid in user_ids:
        await redis.publish(user_channel(uid), data)


async def notify_user_updated(redis, user_id: str, scope: str) -> None:
    """본인 계정 변경(프로필/사진/비서설정/홈레이아웃)을 그 사용자의 모든 접속에 알림.

    채팅 메시지처럼 WS로 푸시되지 않던 항목을 실시간 반영하기 위한 신호.
    [scope]: "profile" | "photo" | "assistant" | "home_layout" — 클라이언트는
    해당 캐시(provider)만 무효화해 다시 불러온다.
    """
    from app.ws.protocol import envelope  # 순환 임포트 회피용 지연 임포트

    await publish_to_users(
        redis, [user_id], envelope("user.updated", None, {"scope": scope})
    )


class ConnectionManager:
    def __init__(self, redis) -> None:
        self._redis = redis
        self._local: dict[str, set[WebSocket]] = {}
        self._pubsub = None
        self._reader_task: asyncio.Task | None = None
        self._lock = asyncio.Lock()

    async def start(self) -> None:
        self._pubsub = self._redis.pubsub()
        self._reader_task = asyncio.create_task(self._reader())

    async def stop(self) -> None:
        if self._reader_task:
            self._reader_task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._reader_task
        if self._pubsub:
            await self._pubsub.aclose()

    async def connect(self, user_id: str, ws: WebSocket) -> None:
        async with self._lock:
            first = user_id not in self._local
            self._local.setdefault(user_id, set()).add(ws)
            if first:
                await self._pubsub.subscribe(user_channel(user_id))

    async def disconnect(self, user_id: str, ws: WebSocket) -> None:
        async with self._lock:
            conns = self._local.get(user_id)
            if not conns:
                return
            conns.discard(ws)
            if not conns:
                del self._local[user_id]
                await self._pubsub.unsubscribe(user_channel(user_id))

    def is_online(self, user_id: str) -> bool:
        return user_id in self._local

    async def _reader(self) -> None:
        while True:
            if not self._pubsub.subscribed:
                await asyncio.sleep(0.2)
                continue
            try:
                msg = await self._pubsub.get_message(ignore_subscribe_messages=True, timeout=1.0)
            except asyncio.CancelledError:
                raise
            except Exception:
                logger.exception("pubsub reader error")
                await asyncio.sleep(1)
                continue
            if msg is None:
                continue
            channel = msg["channel"]
            if isinstance(channel, bytes):
                channel = channel.decode()
            user_id = channel.removeprefix("user:")
            data = msg["data"]
            if isinstance(data, bytes):
                data = data.decode()
            for ws in list(self._local.get(user_id, ())):
                try:
                    await ws.send_text(data)
                except Exception:
                    pass  # 끊긴 소켓은 gateway의 disconnect 처리에 맡긴다
