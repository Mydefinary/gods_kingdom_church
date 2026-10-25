import uuid


def _send(client, u, conv_id, text):
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=u["headers"],
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": text}},
    )
    assert r.status_code == 201, r.text
    return r.json()


def test_bot_dm_exists_with_welcome(client, make_user):
    u = make_user()
    r = client.get("/api/v1/conversations", headers=u["headers"])
    assert r.status_code == 200
    convs = r.json()["conversations"]
    bot_dm = next(c for c in convs if c["type"] == "bot_dm")
    assert bot_dm["last_message"]["sender"]["kind"] == "bot"
    assert bot_dm["unread_count"] == 1


def test_group_conversation_and_cursor_paging(client, make_user):
    a, b = make_user("A"), make_user("B")
    r = client.post(
        "/api/v1/conversations",
        headers=a["headers"],
        json={"type": "group", "member_ids": [b["user"]["id"]], "title": "가족방"},
    )
    assert r.status_code == 201
    conv_id = r.json()["id"]

    ids = [_send(client, a, conv_id, f"메시지 {i}")["message_id"] for i in range(5)]

    # B도 멤버이므로 조회 가능, 최신순 기본
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=b["headers"])
    got = [m["message_id"] for m in r.json()["messages"]]
    assert got == list(reversed(ids))

    # after 커서: 갭 복구 (오름차순)
    r = client.get(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=b["headers"],
        params={"after": ids[2]},
    )
    got = [m["message_id"] for m in r.json()["messages"]]
    assert got == ids[3:]

    # before 커서: 과거 히스토리 (내림차순)
    r = client.get(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=b["headers"],
        params={"before": ids[2], "limit": 2},
    )
    got = [m["message_id"] for m in r.json()["messages"]]
    assert got == [ids[1], ids[0]]


def test_non_member_cannot_read_or_send(client, make_user):
    a, c = make_user(), make_user()
    r = client.post(
        "/api/v1/conversations", headers=a["headers"],
        json={"type": "group", "member_ids": [a["user"]["id"]], "title": "비밀방"},
    )
    conv_id = r.json()["id"]

    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=c["headers"])
    assert r.status_code == 403
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages", headers=c["headers"],
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": "침입"}},
    )
    assert r.status_code == 403


def test_idempotent_send(client, make_user):
    u = make_user()
    conv_id = u["bot_conversation_id"]
    cmid = str(uuid.uuid4())
    body = {"client_msg_id": cmid, "content": {"type": "text", "text": "한 번만"}}
    r1 = client.post(f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"], json=body)
    r2 = client.post(f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"], json=body)
    assert r1.json()["message_id"] == r2.json()["message_id"]


def test_bot_dm_message_enqueues_ai_job(client, make_user):
    import asyncio

    u = make_user()
    _send(client, u, u["bot_conversation_id"], "https://example.com/news 요약해줘")

    async def _stream_len():
        return await client.app.state.redis.xlen("ai:jobs")

    # TestClient의 portal 루프에서 redis 확인
    assert client.portal.call(_stream_len) >= 1
