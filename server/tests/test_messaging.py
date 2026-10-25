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


def _list(client, u, conv_id):
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"])
    assert r.status_code == 200, r.text
    return r.json()["messages"]


def _find(messages, mid):
    return next(m for m in messages if m["message_id"] == mid)


# ---------- 반응 ----------

def test_add_and_remove_reaction(client, make_user):
    a, b = make_user("A"), make_user("B")
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "안녕")["message_id"]

    r = client.post(
        f"/api/v1/messages/{mid}/reactions", headers=b["headers"], json={"emoji": "👍"}
    )
    assert r.status_code == 201, r.text
    reactions = r.json()["reactions"]
    assert reactions == [{"emoji": "👍", "user_ids": [b["user"]["id"]]}]

    # 조회/payload에 반영
    m = _find(_list(client, a, conv), mid)
    assert m["reactions"] == [{"emoji": "👍", "user_ids": [b["user"]["id"]]}]

    # 다른 사용자가 같은 이모지 추가 → user_ids 누적
    r = client.post(
        f"/api/v1/messages/{mid}/reactions", headers=a["headers"], json={"emoji": "👍"}
    )
    assert r.status_code == 201
    uids = r.json()["reactions"][0]["user_ids"]
    assert set(uids) == {a["user"]["id"], b["user"]["id"]}

    # 제거
    r = client.delete(f"/api/v1/messages/{mid}/reactions/👍", headers=b["headers"])
    assert r.status_code == 204
    m = _find(_list(client, a, conv), mid)
    assert m["reactions"] == [{"emoji": "👍", "user_ids": [a["user"]["id"]]}]


def test_duplicate_reaction_ignored(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "중복테스트")["message_id"]

    for _ in range(3):
        r = client.post(
            f"/api/v1/messages/{mid}/reactions", headers=b["headers"], json={"emoji": "❤️"}
        )
        assert r.status_code == 201
    reactions = r.json()["reactions"]
    assert reactions == [{"emoji": "❤️", "user_ids": [b["user"]["id"]]}]


def test_reaction_requires_membership(client, make_user):
    a, b, c = make_user(), make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "비밀")["message_id"]

    r = client.post(
        f"/api/v1/messages/{mid}/reactions", headers=c["headers"], json={"emoji": "👍"}
    )
    assert r.status_code == 403


# ---------- 삭제 ----------

def test_sender_can_soft_delete(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "지울 메시지")["message_id"]

    r = client.delete(f"/api/v1/messages/{mid}", headers=a["headers"])
    assert r.status_code == 204

    m = _find(_list(client, b, conv), mid)
    assert m["deleted"] is True
    assert m["content"] == {"type": "deleted"}
    assert "지울 메시지" not in str(m["content"])


def test_non_sender_cannot_delete(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    mid = _send(client, a, conv, "내 메시지")["message_id"]

    r = client.delete(f"/api/v1/messages/{mid}", headers=b["headers"])
    assert r.status_code == 403
    m = _find(_list(client, a, conv), mid)
    assert m["deleted"] is False


# ---------- 검색 ----------

def test_search_filters_and_excludes_deleted(client, make_user):
    a, b = make_user(), make_user()
    conv = _make_group(client, a, b)
    m1 = _send(client, a, conv, "엔진오일 교환 기록")["message_id"]
    _send(client, a, conv, "전혀 다른 내용")
    m3 = _send(client, a, conv, "엔진오일 다시 점검")["message_id"]

    r = client.get(
        f"/api/v1/conversations/{conv}/messages/search",
        headers=b["headers"],
        params={"q": "엔진오일"},
    )
    assert r.status_code == 200, r.text
    ids = [m["message_id"] for m in r.json()["messages"]]
    assert set(ids) == {m1, m3}
    # 최신순
    assert ids == [m3, m1]

    # 대소문자 무시
    _send(client, a, conv, "Hello World")
    r = client.get(
        f"/api/v1/conversations/{conv}/messages/search",
        headers=b["headers"],
        params={"q": "hello"},
    )
    assert len(r.json()["messages"]) == 1

    # 삭제된 메시지는 제외
    client.delete(f"/api/v1/messages/{m3}", headers=a["headers"])
    r = client.get(
        f"/api/v1/conversations/{conv}/messages/search",
        headers=b["headers"],
        params={"q": "엔진오일"},
    )
    ids = [m["message_id"] for m in r.json()["messages"]]
    assert ids == [m1]


def test_search_requires_membership(client, make_user):
    a, b, c = make_user(), make_user(), make_user()
    conv = _make_group(client, a, b)
    _send(client, a, conv, "기밀")
    r = client.get(
        f"/api/v1/conversations/{conv}/messages/search",
        headers=c["headers"],
        params={"q": "기밀"},
    )
    assert r.status_code == 403


# ---------- 답장 미리보기 ----------

def test_reply_preview_includes_original(client, make_user):
    a, b = make_user("앨리스"), make_user("밥")
    conv = _make_group(client, a, b)
    original = _send(client, a, conv, "원본 메시지입니다")["message_id"]
    reply = _send(client, b, conv, "답장이에요", reply_to=original)["message_id"]

    m = _find(_list(client, a, conv), reply)
    assert m["reply_to"] == original
    assert m["reply_preview"] == {"nickname": "앨리스", "text": "원본 메시지입니다"}


def test_reply_preview_shows_deleted(client, make_user):
    a, b = make_user("앨리스"), make_user("밥")
    conv = _make_group(client, a, b)
    original = _send(client, a, conv, "곧 삭제될 원본")["message_id"]
    reply = _send(client, b, conv, "답장", reply_to=original)["message_id"]
    client.delete(f"/api/v1/messages/{original}", headers=a["headers"])

    m = _find(_list(client, a, conv), reply)
    assert m["reply_preview"]["text"] == "삭제된 메시지"
