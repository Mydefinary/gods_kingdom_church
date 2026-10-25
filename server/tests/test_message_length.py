"""BL-65: 메시지 텍스트 길이 상한(8000자) 테스트 — WS/REST 거부 + 서비스 이중화."""
import uuid


def _recv_type(ws, wanted: str, tries: int = 10):
    for _ in range(tries):
        evt = ws.receive_json()
        if evt["type"] == wanted:
            return evt
    raise AssertionError(f"event {wanted} not received")


def test_ws_rejects_overlong_text(client, make_user):
    """WS로 8001자 전송 → MessageContent 검증 실패 → INVALID_PAYLOAD 에러 프레임."""
    u = make_user()
    with client.websocket_connect(f"/ws?token={u['access_token']}") as ws:
        ws.send_json(
            {
                "type": "message.send",
                "payload": {
                    "client_msg_id": str(uuid.uuid4()),
                    "conversation_id": u["bot_conversation_id"],
                    "content": {"type": "text", "text": "가" * 8001},
                },
            }
        )
        evt = _recv_type(ws, "error")
        assert evt["payload"]["code"] == "INVALID_PAYLOAD"


def test_rest_rejects_overlong_text(client, make_user):
    """REST 폴백 전송으로 8001자 → 422(입력 모델 검증)."""
    u = make_user()
    conv = u["bot_conversation_id"]
    r = client.post(
        f"/api/v1/conversations/{conv}/messages",
        headers=u["headers"],
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": "가" * 8001}},
    )
    assert r.status_code == 422, r.text


def test_rest_allows_exactly_8000(client, make_user):
    """정확히 8000자는 통과(201)."""
    u = make_user()
    conv = u["bot_conversation_id"]
    r = client.post(
        f"/api/v1/conversations/{conv}/messages",
        headers=u["headers"],
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": "가" * 8000}},
    )
    assert r.status_code == 201, r.text


def test_service_rejects_user_but_allows_bot(client, make_user):
    """서비스 이중화: 사용자 발신 8001자는 ValueError로 거부, 봇 발신 장문은 통과."""
    u = make_user()
    conv_id = u["bot_conversation_id"]
    long_text = "가" * 8001

    async def _run():
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import User
        from app.services.bot import get_bot_user
        from app.services.messages import send_message

        settings = get_settings()
        redis = client.app.state.redis

        # 사용자 발신 장문 → ValueError
        async with SessionLocal() as session:
            user = await session.get(User, u["user"]["id"])
            raised = False
            try:
                await send_message(
                    session, redis, settings,
                    conversation_id=conv_id, sender=user,
                    content={"type": "text", "text": long_text},
                )
            except ValueError:
                raised = True
            assert raised, "사용자 장문이 거부되지 않았다"

        # 봇 발신 장문 → 통과(신뢰 경로)
        async with SessionLocal() as session:
            bot = await get_bot_user(session, settings)
            msg, created = await send_message(
                session, redis, settings,
                conversation_id=conv_id, sender=bot,
                content={"type": "text", "text": long_text},
            )
            assert created is True
            assert len(msg.content["text"]) == 8001

    client.portal.call(_run)
