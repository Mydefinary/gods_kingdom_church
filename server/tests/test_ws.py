import uuid


def _open_dm(client, a, b):
    """b를 allow_all_dm으로 열고 a→b DM을 생성해 conversation_id 반환.

    POST /conversations 는 이제 정상 DM 경로와 동일한 승인 정책을 적용하므로,
    직접 DM을 만들려면 상대가 allow_all_dm이어야 한다.
    """
    r = client.patch("/api/v1/me", headers=b["headers"], json={"allow_all_dm": True})
    assert r.status_code == 200, r.text
    r = client.post(
        "/api/v1/conversations", headers=a["headers"],
        json={"type": "dm", "member_ids": [b["user"]["id"]]},
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _recv_type(ws, wanted: str, tries: int = 10):
    """원하는 타입의 이벤트가 올 때까지 수신 (다른 이벤트는 건너뜀)."""
    for _ in range(tries):
        evt = ws.receive_json()
        if evt["type"] == wanted:
            return evt
    raise AssertionError(f"event {wanted} not received")


def test_ws_rejects_bad_token(client):
    with client.websocket_connect("/ws?token=bad-token") as ws:
        # 서버가 4401로 종료한다
        from starlette.testclient import WebSocketDenialResponse  # noqa: F401
        import pytest
        from starlette.websockets import WebSocketDisconnect

        with pytest.raises(WebSocketDisconnect) as exc:
            ws.receive_json()
        assert exc.value.code == 4401


def test_ws_ping_pong(client, make_user):
    u = make_user()
    with client.websocket_connect(f"/ws?token={u['access_token']}") as ws:
        ws.send_json({"type": "ping", "payload": {}})
        evt = _recv_type(ws, "pong")
        assert evt["v"] == 1


def test_ws_realtime_delivery_between_two_users(client, make_user):
    a, b = make_user("A"), make_user("B")
    conv_id = _open_dm(client, a, b)

    with client.websocket_connect(f"/ws?token={a['access_token']}") as ws_a, \
         client.websocket_connect(f"/ws?token={b['access_token']}") as ws_b:
        cmid = str(uuid.uuid4())
        ws_a.send_json({
            "type": "message.send",
            "payload": {"client_msg_id": cmid, "conversation_id": conv_id,
                        "content": {"type": "text", "text": "안녕 B!"}},
        })
        ack = _recv_type(ws_a, "message.ack")
        assert ack["payload"]["client_msg_id"] == cmid
        msg_id = ack["payload"]["message_id"]

        # B가 실시간 수신
        evt = _recv_type(ws_b, "message.new")
        assert evt["payload"]["message_id"] == msg_id
        assert evt["payload"]["content"]["text"] == "안녕 B!"

        # B 읽음 처리 → A에게 read.update 브로드캐스트
        ws_b.send_json({"type": "read.mark",
                        "payload": {"conversation_id": conv_id, "last_read_message_id": msg_id}})
        evt = _recv_type(ws_a, "read.update")
        assert evt["payload"]["user_id"] == b["user"]["id"]
        assert evt["payload"]["last_read_message_id"] == msg_id


def test_ws_typing_broadcast_excludes_sender(client, make_user):
    a, b = make_user(), make_user()
    conv_id = _open_dm(client, a, b)
    with client.websocket_connect(f"/ws?token={a['access_token']}") as ws_a, \
         client.websocket_connect(f"/ws?token={b['access_token']}") as ws_b:
        ws_a.send_json({"type": "typing.start", "payload": {"conversation_id": conv_id}})
        evt = _recv_type(ws_b, "typing")
        assert evt["payload"]["user_id"] == a["user"]["id"]


def test_ws_sync_gap_recovery(client, make_user):
    a, b = make_user(), make_user()
    conv_id = _open_dm(client, a, b)

    # B 접속 중 첫 메시지 수신 → 커서 확보 후 끊김
    with client.websocket_connect(f"/ws?token={b['access_token']}") as ws_b:
        r = client.post(
            f"/api/v1/conversations/{conv_id}/messages", headers=a["headers"],
            json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": "1"}},
        )
        evt = _recv_type(ws_b, "message.new")
        cursor = evt["payload"]["message_id"]

    # 끊긴 동안 2건 발생
    offline_ids = []
    for text in ("2", "3"):
        r = client.post(
            f"/api/v1/conversations/{conv_id}/messages", headers=a["headers"],
            json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": text}},
        )
        offline_ids.append(r.json()["message_id"])

    # 재접속 후 sync.request로 갭 복구
    with client.websocket_connect(f"/ws?token={b['access_token']}") as ws_b:
        ws_b.send_json({"type": "sync.request", "payload": {"cursor": cursor}})
        batch = _recv_type(ws_b, "sync.batch")
        got = [e["payload"]["message_id"] for e in batch["payload"]["events"]]
        assert got == offline_ids
        assert batch["payload"]["next_cursor"] == offline_ids[-1]
        assert batch["payload"]["has_more"] is False
