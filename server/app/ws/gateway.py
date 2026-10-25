import asyncio
import logging

from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from pydantic import ValidationError
from sqlalchemy import select

from app.api.blocks import blocked_user_ids
from app.auth.jwt import TokenError, decode_access_token
from app.config import get_settings
from app.db import SessionLocal
from app.models import ConversationMember, Message, MessageRead, User, utcnow
from app.services.messages import NotAMemberError, get_member_ids, send_message
from app.ws.fanout import publish_to_users
from app.ws.protocol import (
    ClientEvent,
    MessageSendPayload,
    ReadMarkPayload,
    SyncRequestPayload,
    TypingPayload,
    envelope,
    message_payload,
)

logger = logging.getLogger(__name__)
router = APIRouter()

CLOSE_UNAUTHORIZED = 4401
SYNC_BATCH_LIMIT = 200
# BL-71: 쿼리스트링 토큰이 없을 때 첫 프레임 인증을 기다리는 최대 시간(초).
FIRST_FRAME_AUTH_TIMEOUT = 10.0


async def _await_first_frame_token(ws: WebSocket) -> str | None:
    """accept 후 첫 텍스트 프레임 {"type":"auth","token":"<JWT>"}에서 토큰 추출.

    BL-71: 쿼리스트링 `?token=`은 액세스/터널 로그에 토큰이 남으므로, 쿼리파람이 없으면
    첫 프레임으로 토큰을 받는다. 타임아웃·형식 오류·끊김이면 None → 호출부가 4401 close.
    """
    try:
        raw = await asyncio.wait_for(ws.receive_json(), timeout=FIRST_FRAME_AUTH_TIMEOUT)
    except (asyncio.TimeoutError, WebSocketDisconnect):
        return None
    except Exception:
        # 비-JSON 프레임 등 수신 파싱 실패 — 인증 실패로 처리.
        return None
    if not isinstance(raw, dict) or raw.get("type") != "auth":
        return None
    token = raw.get("token")
    if not isinstance(token, str) or not token:
        return None
    return token


@router.websocket("/ws")
async def ws_endpoint(ws: WebSocket):
    settings = get_settings()
    token = ws.query_params.get("token", "")
    await ws.accept()

    # BL-71: 하위호환 — 쿼리파람 토큰이 있으면 기존 경로. 없으면 첫 프레임 인증.
    first_frame_auth = False
    if not token:
        token = await _await_first_frame_token(ws)
        if token is None:
            await ws.close(code=CLOSE_UNAUTHORIZED)
            return
        first_frame_auth = True

    try:
        user_id = decode_access_token(token, settings)
    except TokenError:
        await ws.close(code=CLOSE_UNAUTHORIZED)
        return

    async with SessionLocal() as session:
        user = await session.get(User, user_id)
    # 메신저는 승인 교인 전용(PRD 5.6·5.7) — 승인 대기·거절 계정은 연결 거부.
    if user is None or user.is_bot or user.approval_status != "approved":
        await ws.close(code=CLOSE_UNAUTHORIZED)
        return

    # 첫 프레임 인증 경로는 검증 성공을 명시 통지(앱이 이후 정상 프레임 전송).
    # 프로토콜: 인바운드 {"type":"auth","token":...}에 대응하는 원시 프레임 {"type":"auth.ok"}.
    if first_frame_auth:
        await ws.send_json({"type": "auth.ok"})

    manager = ws.app.state.manager
    redis = ws.app.state.redis
    await manager.connect(user.id, ws)
    try:
        while True:
            raw = await ws.receive_json()
            try:
                event = ClientEvent.model_validate(raw)
                await _handle(ws, redis, settings, user, event)
            except (ValidationError, NotAMemberError, KeyError, ValueError) as e:
                await ws.send_json(
                    envelope("error", None, {"code": "INVALID_PAYLOAD", "message": str(e)})
                )
            except WebSocketDisconnect:
                # 연결 종료는 바깥에서 처리(정상 정리 경로).
                raise
            except Exception:
                # BL-72: 예상 못한 예외로 리더 루프(→ 연결)가 죽지 않게 격리.
                # 로깅 후 일반 오류만 통지하고 연결은 유지한다.
                logger.exception("ws _handle unexpected error (user=%s)", user.id)
                try:
                    await ws.send_json(
                        envelope("error", None,
                                 {"code": "INTERNAL", "message": "처리 중 오류가 발생했어요."})
                    )
                except Exception:
                    pass
    except WebSocketDisconnect:
        pass
    finally:
        await manager.disconnect(user.id, ws)


async def _handle(ws: WebSocket, redis, settings, user: User, event: ClientEvent) -> None:
    if event.type == "ping":
        await ws.send_json(envelope("pong", None, {}))
        return

    if event.type == "message.send":
        p = MessageSendPayload.model_validate(event.payload)
        content = p.content.model_dump(exclude_none=True)
        if p.action_id:
            content["action_id"] = p.action_id
        async with SessionLocal() as session:
            msg, _created = await send_message(
                session,
                redis,
                settings,
                conversation_id=p.conversation_id,
                sender=user,
                content=content,
                client_msg_id=p.client_msg_id,
                reply_to=p.reply_to,
            )
        await ws.send_json(
            envelope(
                "message.ack",
                p.conversation_id,
                {"client_msg_id": p.client_msg_id, "message_id": msg.id,
                 "ts": msg.created_at.isoformat() if msg.created_at else None},
            )
        )
        return

    if event.type == "read.mark":
        p = ReadMarkPayload.model_validate(event.payload)
        async with SessionLocal() as session:
            member = await session.get(ConversationMember, (p.conversation_id, user.id))
            if member is None:
                raise NotAMemberError(p.conversation_id)
            read = await session.get(MessageRead, (p.conversation_id, user.id))
            if read is None:
                session.add(
                    MessageRead(
                        conversation_id=p.conversation_id,
                        user_id=user.id,
                        last_read_message_id=p.last_read_message_id,
                    )
                )
            elif read.last_read_message_id < p.last_read_message_id:
                read.last_read_message_id = p.last_read_message_id
                read.updated_at = utcnow()
            await session.commit()
            member_ids = await get_member_ids(session, p.conversation_id)
        await publish_to_users(
            redis,
            member_ids,
            envelope(
                "read.update",
                p.conversation_id,
                {"conversation_id": p.conversation_id, "user_id": user.id,
                 "last_read_message_id": p.last_read_message_id},
            ),
        )
        return

    if event.type == "typing.start":
        p = TypingPayload.model_validate(event.payload)
        async with SessionLocal() as session:
            member = await session.get(ConversationMember, (p.conversation_id, user.id))
            if member is None:
                raise NotAMemberError(p.conversation_id)
            member_ids = await get_member_ids(session, p.conversation_id)
        await publish_to_users(
            redis,
            [m for m in member_ids if m != user.id],
            envelope("typing", p.conversation_id,
                     {"conversation_id": p.conversation_id, "user_id": user.id}),
        )
        return

    if event.type == "sync.request":
        p = SyncRequestPayload.model_validate(event.payload)
        events: list[dict] = []
        next_cursor = p.cursor
        has_more = False
        if p.cursor:
            async with SessionLocal() as session:
                rows = (
                    await session.execute(
                        select(Message, User)
                        .join(User, User.id == Message.sender_id)
                        .join(ConversationMember,
                              ConversationMember.conversation_id == Message.conversation_id)
                        .where(ConversationMember.user_id == user.id, Message.id > p.cursor)
                        .order_by(Message.id.asc())
                        .limit(SYNC_BATCH_LIMIT + 1)
                    )
                ).all()
                # IMP-37: 갭 복구(sync) 배치에서도 차단 상대 발신 메시지는 소프트 숨김.
                blocked = await blocked_user_ids(session, user.id)
            # has_more/next_cursor는 (필터 전) 실제 스캔 범위 기준으로 산정해야
            # 커서가 항상 전진하고, 한 배치가 전부 차단 발신이어도 다음 sync로 진행된다.
            has_more = len(rows) > SYNC_BATCH_LIMIT
            rows = rows[:SYNC_BATCH_LIMIT]
            if rows:
                next_cursor = rows[-1][0].id
            if blocked:
                rows = [(m, u) for m, u in rows if m.sender_id not in blocked]
            for m, u in rows:
                events.append(envelope("message.new", m.conversation_id, message_payload(m, u)))
        await ws.send_json(
            envelope("sync.batch", None,
                     {"events": events, "next_cursor": next_cursor, "has_more": has_more})
        )
        return

    # 모르는 타입은 계약상 무시
