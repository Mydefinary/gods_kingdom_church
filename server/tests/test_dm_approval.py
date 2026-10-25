"""대화 승인제 테스트(개인 QR 명함은 데이터 최소화로 제거)."""


def _set_allow_all(client, u, value: bool):
    r = client.patch("/api/v1/me", headers=u["headers"], json={"allow_all_dm": value})
    assert r.status_code == 200, r.text
    return r.json()


# ---------- allow_all_dm 토글 ----------

def test_allow_all_dm_defaults_off(client, make_user):
    a = make_user("기본오프")
    r = client.get("/api/v1/me", headers=a["headers"])
    assert r.status_code == 200
    assert r.json()["allow_all_dm"] is False


def test_allow_all_dm_toggle(client, make_user):
    a = make_user("토글유저")
    out = _set_allow_all(client, a, True)
    assert out["allow_all_dm"] is True
    out = _set_allow_all(client, a, False)
    assert out["allow_all_dm"] is False


# ---------- DM 분기: allow_all_dm ----------

def test_dm_blocked_creates_request_when_target_off(client, make_user):
    """상대가 OFF(기본)면 DM 대신 대화 요청이 생성된다."""
    a = make_user("요청자")
    b = make_user("승인필요대상")

    r = client.post("/api/v1/dm-requests", headers=a["headers"], json={"target_id": b["user"]["id"]})
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "pending"
    assert "request_id" in r.json()
    assert "conversation_id" not in r.json()


def test_dm_immediate_when_target_allow_all(client, make_user):
    """상대가 allow_all_dm이면 즉시 DM이 생성된다."""
    a = make_user("바로연결자")
    b = make_user("모두허용대상")
    _set_allow_all(client, b, True)

    r = client.post("/api/v1/dm-requests", headers=a["headers"], json={"target_id": b["user"]["id"]})
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "connected"
    assert r.json()["conversation_id"]


def test_dm_existing_conversation_bypasses_policy(client, make_user):
    """이미 dm이 있으면 상대가 OFF여도 그 대화를 반환한다."""
    a = make_user("기존대화A")
    b = make_user("기존대화B")
    _set_allow_all(client, b, True)
    r1 = client.post("/api/v1/dm-requests", headers=a["headers"], json={"target_id": b["user"]["id"]})
    conv_id = r1.json()["conversation_id"]

    # b가 다시 OFF로 바꿔도 기존 대화는 유지.
    _set_allow_all(client, b, False)
    r2 = client.post("/api/v1/dm-requests", headers=a["headers"], json={"target_id": b["user"]["id"]})
    assert r2.json()["status"] == "connected"
    assert r2.json()["conversation_id"] == conv_id


# ---------- 대화 요청 생성/목록/승인/거절/철회 ----------

def test_request_create_and_incoming_list(client, make_user):
    a = make_user("보낸이")
    b = make_user("받는이")

    r = client.post(
        "/api/v1/dm-requests",
        headers=a["headers"],
        json={"target_id": b["user"]["id"], "message": "안녕하세요!"},
    )
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "pending"

    # b의 받은 요청
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert r.status_code == 200
    reqs = r.json()["requests"]
    assert len(reqs) == 1
    assert reqs[0]["requester_id"] == a["user"]["id"]
    assert reqs[0]["message"] == "안녕하세요!"
    assert reqs[0]["other"]["nickname"] == "보낸이"

    # a의 보낸 요청
    r = client.get("/api/v1/dm-requests/outgoing", headers=a["headers"])
    assert len(r.json()["requests"]) == 1

    # 카운트
    r = client.get("/api/v1/dm-requests/incoming/count", headers=b["headers"])
    assert r.json()["count"] == 1


def test_request_dedup_pending(client, make_user):
    a = make_user("중복보낸이")
    b = make_user("중복받는이")
    r1 = client.post("/api/v1/dm-requests", headers=a["headers"],
                     json={"target_id": b["user"]["id"]})
    r2 = client.post("/api/v1/dm-requests", headers=a["headers"],
                     json={"target_id": b["user"]["id"]})
    assert r1.json()["request_id"] == r2.json()["request_id"]
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert len(r.json()["requests"]) == 1


def test_request_to_allow_all_connects_immediately(client, make_user):
    a = make_user("즉시보낸이")
    b = make_user("즉시받는이")
    _set_allow_all(client, b, True)
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    assert r.json()["status"] == "connected"
    assert r.json()["conversation_id"]


def test_request_accept_creates_dm(client, make_user):
    a = make_user("승인보낸이")
    b = make_user("승인받는이")
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"], "message": "처음 뵙겠습니다"})
    req_id = r.json()["request_id"]

    r = client.post(f"/api/v1/dm-requests/{req_id}/accept", headers=b["headers"])
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "accepted"
    conv_id = r.json()["conversation_id"]
    assert conv_id

    # 요청 메시지가 첫 메시지로 들어갔는지
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=b["headers"])
    texts = [m["content"].get("text") for m in r.json()["messages"]]
    assert "처음 뵙겠습니다" in texts

    # 양쪽 모두 그 대화의 멤버 → a도 접근 가능
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=a["headers"])
    assert r.status_code == 200


def test_request_accept_idempotent(client, make_user):
    a = make_user("멱등승인A")
    b = make_user("멱등승인B")
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    req_id = r.json()["request_id"]
    r1 = client.post(f"/api/v1/dm-requests/{req_id}/accept", headers=b["headers"])
    r2 = client.post(f"/api/v1/dm-requests/{req_id}/accept", headers=b["headers"])
    assert r1.json()["conversation_id"] == r2.json()["conversation_id"]


def test_request_reject(client, make_user):
    a = make_user("거절보낸이")
    b = make_user("거절받는이")
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    req_id = r.json()["request_id"]
    r = client.post(f"/api/v1/dm-requests/{req_id}/reject", headers=b["headers"])
    assert r.status_code == 200
    assert r.json()["status"] == "rejected"
    # pending 카운트 0
    r = client.get("/api/v1/dm-requests/incoming/count", headers=b["headers"])
    assert r.json()["count"] == 0


def test_request_withdraw(client, make_user):
    a = make_user("철회보낸이")
    b = make_user("철회받는이")
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    req_id = r.json()["request_id"]
    r = client.delete(f"/api/v1/dm-requests/{req_id}", headers=a["headers"])
    assert r.status_code == 204
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert len(r.json()["requests"]) == 0


def test_accept_authz_only_target(client, make_user):
    """승인은 대상 본인만. 제3자/요청자는 404."""
    a = make_user("권한A")
    b = make_user("권한B")
    c = make_user("권한C")
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    req_id = r.json()["request_id"]
    # 요청자 본인이 승인 시도 → 404
    assert client.post(f"/api/v1/dm-requests/{req_id}/accept",
                       headers=a["headers"]).status_code == 404
    # 제3자 → 404
    assert client.post(f"/api/v1/dm-requests/{req_id}/accept",
                       headers=c["headers"]).status_code == 404


def test_request_self_rejected(client, make_user):
    a = make_user("자기요청")
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": a["user"]["id"]})
    assert r.status_code == 422


# ---------- QR 명함 ----------
