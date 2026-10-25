"""IMP-37 — 차단 사용자 메시지 소프트 숨김.

이미 개설된 대화(1:1 DM·그룹)에서 차단 상대가 보낸 메시지를 요청자 시점 조회
결과에서 숨긴다(메시지 자체는 삭제하지 않음). 차단 해제 시 다시 보인다.
본인·봇 메시지는 숨기지 않는다. 양방향(둘 중 한쪽이 차단) 일관.
"""
import uuid


def _send(client, u, conv_id, text):
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=u["headers"],
        json={"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": text}},
    )
    assert r.status_code == 201, r.text
    return r.json()


def _group(client, owner, others, title="방"):
    r = client.post(
        "/api/v1/conversations",
        headers=owner["headers"],
        json={"type": "group", "member_ids": [o["user"]["id"] for o in others], "title": title},
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _list_ids(client, u, conv_id):
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"])
    assert r.status_code == 200, r.text
    return [m["message_id"] for m in r.json()["messages"]]


def test_group_blocked_sender_messages_hidden_from_list(client, make_user):
    a, b = make_user("숨김A"), make_user("숨김B")
    conv = _group(client, a, [b])

    a_msg = _send(client, a, conv, "내 메시지")["message_id"]
    b_msg = _send(client, b, conv, "차단대상 메시지")["message_id"]

    # 차단 전: a는 둘 다 본다
    assert set(_list_ids(client, a, conv)) == {a_msg, b_msg}

    # a가 b를 차단 → b 메시지는 a 목록에서 사라지고, 본인 메시지는 유지
    client.post("/api/v1/blocks", headers=a["headers"], json={"user_id": b["user"]["id"]})
    ids = _list_ids(client, a, conv)
    assert a_msg in ids
    assert b_msg not in ids

    # 차단은 양방향: b 시점에서도 a(차단 관계 상대) 메시지는 숨고 본인 것만 보인다.
    ids_b = _list_ids(client, b, conv)
    assert b_msg in ids_b
    assert a_msg not in ids_b

    # 해제 시 양쪽 모두 다시 보인다
    client.delete(f"/api/v1/blocks/{b['user']['id']}", headers=a["headers"])
    assert set(_list_ids(client, a, conv)) == {a_msg, b_msg}
    assert set(_list_ids(client, b, conv)) == {a_msg, b_msg}


def test_block_is_bidirectional(client, make_user):
    """b가 a를 차단해도(반대 방향) a 시점에서 b 메시지가 숨겨진다."""
    a, b = make_user("양방A"), make_user("양방B")
    conv = _group(client, a, [b])
    a_msg = _send(client, a, conv, "a")["message_id"]
    b_msg = _send(client, b, conv, "b")["message_id"]

    client.post("/api/v1/blocks", headers=b["headers"], json={"user_id": a["user"]["id"]})

    ids = _list_ids(client, a, conv)
    assert a_msg in ids
    assert b_msg not in ids


def test_blocked_messages_hidden_in_search(client, make_user):
    a, b = make_user("검색A"), make_user("검색B")
    conv = _group(client, a, [b])
    _send(client, a, conv, "키워드 내것")
    _send(client, b, conv, "키워드 상대것")

    client.post("/api/v1/blocks", headers=a["headers"], json={"user_id": b["user"]["id"]})

    r = client.get(
        f"/api/v1/conversations/{conv}/messages/search",
        headers=a["headers"],
        params={"q": "키워드"},
    )
    assert r.status_code == 200, r.text
    texts = [(m["content"] or {}).get("text") for m in r.json()["messages"]]
    assert "키워드 내것" in texts
    assert "키워드 상대것" not in texts

    # 해제 후 다시 검색되면 양쪽 모두
    client.delete(f"/api/v1/blocks/{b['user']['id']}", headers=a["headers"])
    r = client.get(
        f"/api/v1/conversations/{conv}/messages/search",
        headers=a["headers"],
        params={"q": "키워드"},
    )
    texts = [(m["content"] or {}).get("text") for m in r.json()["messages"]]
    assert "키워드 상대것" in texts


def test_bot_and_own_messages_not_hidden(client, make_user):
    """봇 메시지(웰컴)와 본인 메시지는 숨김 대상이 아니다."""
    a, b = make_user("봇보존A"), make_user("봇보존B")
    # a가 b를 차단해도 a의 bot_dm(웰컴 봇 메시지)·본인 메시지는 그대로.
    client.post("/api/v1/blocks", headers=a["headers"], json={"user_id": b["user"]["id"]})

    ids = _list_ids(client, a, a["bot_conversation_id"])
    assert len(ids) >= 1  # 봇 웰컴 메시지 유지

    own = _send(client, a, a["bot_conversation_id"], "내 발화")["message_id"]
    assert own in _list_ids(client, a, a["bot_conversation_id"])


def test_no_block_no_change(client, make_user):
    """차단이 없으면 회귀 0 — 모든 메시지가 그대로 보인다."""
    a, b = make_user("회귀A"), make_user("회귀B")
    conv = _group(client, a, [b])
    a_msg = _send(client, a, conv, "a")["message_id"]
    b_msg = _send(client, b, conv, "b")["message_id"]
    assert set(_list_ids(client, a, conv)) == {a_msg, b_msg}
    assert set(_list_ids(client, b, conv)) == {a_msg, b_msg}


def test_conversation_list_preview_hides_blocked_last_message(client, make_user):
    """대화 목록의 마지막 메시지 미리보기에서도 차단 상대 발신은 숨긴다."""
    a, b = make_user("미리A"), make_user("미리B")
    conv = _group(client, a, [b])
    _send(client, a, conv, "내 미리보기")
    _send(client, b, conv, "차단상대 미리보기")  # 마지막 메시지 = 차단 대상

    client.post("/api/v1/blocks", headers=a["headers"], json={"user_id": b["user"]["id"]})

    r = client.get("/api/v1/conversations", headers=a["headers"])
    assert r.status_code == 200
    conv_entry = next(c for c in r.json()["conversations"] if c["id"] == conv)
    last = conv_entry["last_message"]
    # 미리보기는 차단 상대 메시지가 아니라 그 이전 본인 메시지여야 한다
    assert last is not None
    assert last["content"]["text"] == "내 미리보기"
    # 차단 상대 발신 메시지는 안 읽음 수에도 반영되지 않음
    assert conv_entry["unread_count"] == 0
