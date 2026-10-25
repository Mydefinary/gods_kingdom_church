"""텔레그램형 기능: 편집·전달·고정·대화 상태·프로필 bio."""
import uuid


def _make_group(client, a, b):
    r = client.post(
        "/api/v1/conversations",
        headers=a["headers"],
        json={"type": "group", "member_ids": [b["user"]["id"]], "title": "가족방"},
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _send(client, u, conv_id, text, reply_to=None):
    body = {"client_msg_id": str(uuid.uuid4()), "content": {"type": "text", "text": text}}
    if reply_to:
        body["reply_to"] = reply_to
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"], json=body
    )
    assert r.status_code == 201, r.text
    return r.json()


def _list_msgs(client, u, conv_id):
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"])
    assert r.status_code == 200, r.text
    return r.json()["messages"]


def _find(messages, mid):
    return next(m for m in messages if m["message_id"] == mid)


def _conv(client, u, conv_id):
    r = client.get("/api/v1/conversations", headers=u["headers"])
    assert r.status_code == 200, r.text
    return next(c for c in r.json()["conversations"] if c["id"] == conv_id)


# ---------- 편집 ----------

def test_sender_can_edit(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "원래 내용")["message_id"]

    r = client.patch(f"/api/v1/messages/{mid}", headers=a["headers"], json={"text": "수정된 내용"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["edited"] is True
    assert body["content"]["text"] == "수정된 내용"

    # 다른 멤버 조회에도 반영
    m = _find(_list_msgs(client, b, conv), mid)
    assert m["edited"] is True
    assert m["content"]["text"] == "수정된 내용"


def test_non_sender_cannot_edit(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "내 메시지")["message_id"]

    r = client.patch(f"/api/v1/messages/{mid}", headers=b["headers"], json={"text": "남의 글 수정"})
    assert r.status_code == 403


def test_cannot_edit_deleted(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "곧 삭제")["message_id"]
    assert client.delete(f"/api/v1/messages/{mid}", headers=a["headers"]).status_code == 204

    r = client.patch(f"/api/v1/messages/{mid}", headers=a["headers"], json={"text": "수정 시도"})
    assert r.status_code == 409


# ---------- 전달 ----------

def test_forward_creates_message_with_origin(client, make_user):
    a, b = make_user("앨리스"), make_user("밥")
    src = _make_group(client, a, b)
    dst = _make_group(client, a, b)
    mid = _send(client, a, src, "전달할 메시지")["message_id"]

    # 밥이 자기가 멤버인 대상 대화로 전달
    r = client.post(
        f"/api/v1/messages/{mid}/forward", headers=b["headers"], json={"conversation_id": dst}
    )
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["conversation_id"] == dst
    assert body["content"]["text"] == "전달할 메시지"
    assert body["content"]["forwarded_from"] == "앨리스"
    # 발신자는 전달한 사람
    assert body["sender"]["id"] == b["user"]["id"]

    # 대상 대화에 실제 새 메시지로 존재
    msgs = _list_msgs(client, a, dst)
    assert any(m["content"].get("forwarded_from") == "앨리스" for m in msgs)


def test_forward_requires_target_membership(client, make_user):
    a, b, c = make_user(), make_user(), make_user()
    src = _make_group(client, a, b)
    other = _make_group(client, a, c)  # b는 멤버 아님
    mid = _send(client, a, src, "비밀 전달")["message_id"]

    r = client.post(
        f"/api/v1/messages/{mid}/forward", headers=b["headers"], json={"conversation_id": other}
    )
    assert r.status_code == 403


# ---------- 고정 ----------

def test_pin_and_unpin(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "고정할 공지")["message_id"]

    r = client.post(f"/api/v1/conversations/{conv}/pin", headers=a["headers"], json={"message_id": mid})
    assert r.status_code == 200, r.text

    c = _conv(client, b, conv)
    assert c["pinned_message"] is not None
    assert c["pinned_message"]["message_id"] == mid
    assert c["pinned_message"]["content"]["text"] == "고정할 공지"

    # 해제
    r = client.delete(f"/api/v1/conversations/{conv}/pin", headers=a["headers"])
    assert r.status_code == 204
    c = _conv(client, b, conv)
    assert c["pinned_message"] is None


def test_pin_requires_membership(client, make_user):
    a, b, c = make_user(), make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "공지")["message_id"]

    r = client.post(f"/api/v1/conversations/{conv}/pin", headers=c["headers"], json={"message_id": mid})
    assert r.status_code == 403


# ---------- 대화 상태 ----------

def test_conversation_state_updates(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)

    # 기본값
    c = _conv(client, a, conv)
    assert c["muted"] is False and c["pinned"] is False and c["archived"] is False

    r = client.patch(
        f"/api/v1/conversations/{conv}/state",
        headers=a["headers"],
        json={"muted": True, "pinned": True},
    )
    assert r.status_code == 200, r.text
    assert r.json() == {"muted": True, "pinned": True, "archived": False}

    # 목록에 반영 + 호출자 한정(밥은 영향 없음)
    assert _conv(client, a, conv)["muted"] is True
    assert _conv(client, a, conv)["pinned"] is True
    assert _conv(client, b, conv)["muted"] is False
    assert _conv(client, b, conv)["pinned"] is False

    # 부분 갱신: archived만
    r = client.patch(
        f"/api/v1/conversations/{conv}/state", headers=a["headers"], json={"archived": True}
    )
    assert r.json() == {"muted": True, "pinned": True, "archived": True}


def test_pinned_conversation_sorts_first(client, make_user):
    a, b = make_user(), make_user()
    older = _make_group(client, a, b)
    _send(client, a, older, "오래된 대화")
    newer = _make_group(client, a, b)
    _send(client, a, newer, "최신 대화")

    # 기본: 최신 대화가 먼저
    r = client.get("/api/v1/conversations", headers=a["headers"])
    ids = [c["id"] for c in r.json()["conversations"]]
    assert ids.index(newer) < ids.index(older)

    # older를 고정하면 older가 먼저
    client.patch(f"/api/v1/conversations/{older}/state", headers=a["headers"], json={"pinned": True})
    r = client.get("/api/v1/conversations", headers=a["headers"])
    ids = [c["id"] for c in r.json()["conversations"]]
    assert ids.index(older) < ids.index(newer)


# ---------- 프로필 bio ----------

def test_update_bio(client, make_user):
    a = make_user("호아")

    r = client.get("/api/v1/me", headers=a["headers"])
    assert r.status_code == 200
    assert r.json()["bio"] is None

    r = client.patch("/api/v1/me", headers=a["headers"], json={"bio": "안녕하세요, 가족 비서를 씁니다."})
    assert r.status_code == 200, r.text
    assert r.json()["bio"] == "안녕하세요, 가족 비서를 씁니다."

    # GET /me에도 반영
    assert client.get("/api/v1/me", headers=a["headers"]).json()["bio"] == "안녕하세요, 가족 비서를 씁니다."
