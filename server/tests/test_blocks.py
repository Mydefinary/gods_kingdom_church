"""BL-26 — 사용자 차단(Block) 테스트.

차단 → DM 요청 거부/숨김, 신규 DM 개설 차단, 해제, 목록, 본인차단 400.
"""


def test_block_create_list_delete(client, make_user):
    a = make_user("차단주체")
    b = make_user("차단대상")

    # 차단 생성
    r = client.post("/api/v1/blocks", headers=a["headers"],
                    json={"user_id": b["user"]["id"]})
    assert r.status_code == 201, r.text
    assert r.json()["blocked_user_id"] == b["user"]["id"]

    # 목록에 노출
    r = client.get("/api/v1/blocks", headers=a["headers"])
    assert r.status_code == 200
    blocks = r.json()["blocks"]
    assert len(blocks) == 1
    assert blocks[0]["user_id"] == b["user"]["id"]
    assert blocks[0]["nickname"] == "차단대상"

    # 해제
    r = client.delete(f"/api/v1/blocks/{b['user']['id']}", headers=a["headers"])
    assert r.status_code == 204
    r = client.get("/api/v1/blocks", headers=a["headers"])
    assert len(r.json()["blocks"]) == 0


def test_block_idempotent(client, make_user):
    a = make_user("멱등차단A")
    b = make_user("멱등차단B")
    r1 = client.post("/api/v1/blocks", headers=a["headers"],
                     json={"user_id": b["user"]["id"]})
    r2 = client.post("/api/v1/blocks", headers=a["headers"],
                     json={"user_id": b["user"]["id"]})
    assert r1.status_code == 201
    assert r2.status_code == 201
    r = client.get("/api/v1/blocks", headers=a["headers"])
    assert len(r.json()["blocks"]) == 1


def test_block_self_400(client, make_user):
    a = make_user("자기차단")
    r = client.post("/api/v1/blocks", headers=a["headers"],
                    json={"user_id": a["user"]["id"]})
    assert r.status_code == 400


def test_block_unknown_user_404(client, make_user):
    a = make_user("없는유저차단")
    r = client.post("/api/v1/blocks", headers=a["headers"],
                    json={"user_id": "01XXXXXXXXXXXXXXXXXXXXXXXX"})
    assert r.status_code == 404


def test_blocked_target_rejects_dm_request(client, make_user):
    """b가 a를 차단하면 a가 보낸 DM 요청은 숨김(rejected)되고 b의 incoming에 안 뜬다."""
    a = make_user("요청자차단당함")
    b = make_user("수신자차단함")

    # b가 a를 차단
    client.post("/api/v1/blocks", headers=b["headers"],
                json={"user_id": a["user"]["id"]})

    # a가 b에게 DM 요청 → rejected(숨김), 실제 요청 미생성
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "rejected"
    assert "request_id" not in r.json()

    # b의 incoming에 아무것도 없음
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert len(r.json()["requests"]) == 0


def test_blocker_cannot_dm_blocked(client, make_user):
    """a가 b를 차단하면 a도 b와 신규 DM을 못 연다(POST /conversations dm 403, 요청은 rejected)."""
    a = make_user("차단한쪽")
    b = make_user("차단된쪽")
    client.post("/api/v1/blocks", headers=a["headers"],
                json={"user_id": b["user"]["id"]})

    r = client.post("/api/v1/conversations", headers=a["headers"],
                    json={"type": "dm", "member_ids": [b["user"]["id"]]})
    assert r.status_code == 403
    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    assert r.json()["status"] == "rejected"


def test_unblock_restores_dm_request(client, make_user):
    """차단 해제 후에는 DM 요청이 정상 생성된다."""
    a = make_user("해제후요청자")
    b = make_user("해제후수신자")
    client.post("/api/v1/blocks", headers=b["headers"],
                json={"user_id": a["user"]["id"]})
    client.delete(f"/api/v1/blocks/{a['user']['id']}", headers=b["headers"])

    r = client.post("/api/v1/dm-requests", headers=a["headers"],
                    json={"target_id": b["user"]["id"]})
    assert r.json()["status"] == "pending"
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert len(r.json()["requests"]) == 1
