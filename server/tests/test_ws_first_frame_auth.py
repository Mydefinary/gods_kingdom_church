"""BL-71 WS 첫 프레임 인증(쿼리스트링 토큰 제거) + BL-72③ _handle 예외 격리."""
import pytest
from starlette.websockets import WebSocketDisconnect


def _recv_type(ws, wanted: str, tries: int = 10):
    for _ in range(tries):
        evt = ws.receive_json()
        if evt["type"] == wanted:
            return evt
    raise AssertionError(f"event {wanted} not received")


# ─── BL-71 첫 프레임 인증 ────────────────────────────────────────

def test_first_frame_auth_success(client, make_user):
    """쿼리파람 없이 접속 → {"type":"auth","token":..} 프레임 → auth.ok 후 정상 동작."""
    u = make_user()
    with client.websocket_connect("/ws") as ws:
        ws.send_json({"type": "auth", "token": u["access_token"]})
        ack = ws.receive_json()
        assert ack["type"] == "auth.ok"
        # 인증 후 정상 프레임 처리
        ws.send_json({"type": "ping", "payload": {}})
        assert _recv_type(ws, "pong")


def test_first_frame_auth_bad_token_closes_4401(client):
    with client.websocket_connect("/ws") as ws:
        ws.send_json({"type": "auth", "token": "bad-token"})
        with pytest.raises(WebSocketDisconnect) as exc:
            ws.receive_json()
        assert exc.value.code == 4401


def test_first_frame_wrong_type_closes_4401(client, make_user):
    """첫 프레임이 auth 타입이 아니면 인증 실패로 4401 close."""
    u = make_user()
    with client.websocket_connect("/ws") as ws:
        ws.send_json({"type": "ping", "payload": {}})
        with pytest.raises(WebSocketDisconnect) as exc:
            ws.receive_json()
        assert exc.value.code == 4401


def test_first_frame_missing_token_closes_4401(client):
    with client.websocket_connect("/ws") as ws:
        ws.send_json({"type": "auth"})
        with pytest.raises(WebSocketDisconnect) as exc:
            ws.receive_json()
        assert exc.value.code == 4401


def test_query_param_token_still_works(client, make_user):
    """하위호환: 기존 ?token= 경로는 그대로 동작(auth.ok 없이 바로 정상)."""
    u = make_user()
    with client.websocket_connect(f"/ws?token={u['access_token']}") as ws:
        ws.send_json({"type": "ping", "payload": {}})
        assert _recv_type(ws, "pong")


# ─── BL-72③ _handle 광역 예외 격리 ─────────────────────────────

def test_handle_isolates_unexpected_error(client, make_user, monkeypatch):
    """_handle에서 예상 못한 예외가 나도 연결이 죽지 않고 error 통지 후 유지된다."""
    from app.ws import gateway

    async def _boom(*args, **kwargs):
        raise RuntimeError("unexpected")

    monkeypatch.setattr(gateway, "_handle", _boom)
    u = make_user()
    with client.websocket_connect(f"/ws?token={u['access_token']}") as ws:
        ws.send_json({"type": "ping", "payload": {}})
        evt = _recv_type(ws, "error")
        assert evt["payload"]["code"] == "INTERNAL"
        # 연결이 유지돼 다음 프레임도 받을 수 있어야 한다.
        ws.send_json({"type": "ping", "payload": {}})
        evt2 = _recv_type(ws, "error")
        assert evt2["payload"]["code"] == "INTERNAL"
