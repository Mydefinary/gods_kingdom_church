"""'나와의 채팅방'(self) 서버 테스트 (세바스찬 BL-40 승계, 구독 게이팅은 제거).

검증 범위:
- 승인 교인은 바로 사용, 승인 대기 계정은 403
- get-or-create 멱등성(두 번 호출 시 같은 id, 항상 200)
- self 대화 메시지 전송/조회 + 봇 자동응답 미발생
"""
import uuid


def _auth(u):
    return u["headers"]


def test_self_blocked_for_pending_user(client, make_user):
    u = make_user(approved=False)
    r = client.post("/api/v1/conversations/self", headers=_auth(u))
    assert r.status_code == 403, r.text


def test_self_get_or_create_idempotent(client, make_user):
    u = make_user()
    r1 = client.post("/api/v1/conversations/self", headers=_auth(u))
    assert r1.status_code == 200, r1.text
    assert r1.json()["type"] == "self"
    r2 = client.post("/api/v1/conversations/self", headers=_auth(u))
    assert r2.status_code == 200, r2.text
    assert r1.json()["id"] == r2.json()["id"]


def test_self_message_send_and_list(client, make_user):
    """self 대화에 메시지 전송(201) → 조회 시 그 메시지만(봇 자동응답 없음)."""
    u = make_user()
    conv_id = client.post("/api/v1/conversations/self", headers=_auth(u)).json()["id"]

    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=_auth(u),
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": "내 메모"}},
    )
    assert r.status_code == 201, r.text

    r2 = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=_auth(u))
    assert r2.status_code == 200, r2.text
    msgs = r2.json()["messages"]
    assert len(msgs) == 1
    assert msgs[0]["content"]["text"] == "내 메모"
