"""IMP-32 — DM 요청 자기소개(intro ≤20자) 저장·노출 테스트."""


def test_intro_stored_and_visible_in_incoming(client, make_user):
    a = make_user("소개보낸이")
    b = make_user("소개받는이")
    r = client.post(
        "/api/v1/dm-requests",
        headers=a["headers"],
        json={"target_id": b["user"]["id"], "intro": "옆집 김철수입니다"},
    )
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "pending"

    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    reqs = r.json()["requests"]
    assert len(reqs) == 1
    assert reqs[0]["intro"] == "옆집 김철수입니다"


def test_intro_truncated_to_20_chars(client, make_user):
    a = make_user("긴소개보낸이")
    b = make_user("긴소개받는이")
    long_intro = "가나다라마바사아자차카타파하가나다라마바사"  # 21자
    assert len(long_intro) > 20
    r = client.post(
        "/api/v1/dm-requests",
        headers=a["headers"],
        json={"target_id": b["user"]["id"], "intro": long_intro},
    )
    assert r.status_code == 201, r.text

    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    intro = r.json()["requests"][0]["intro"]
    assert intro == long_intro[:20]
    assert len(intro) == 20


def test_intro_optional_defaults_none(client, make_user):
    a = make_user("무소개보낸이")
    b = make_user("무소개받는이")
    r = client.post(
        "/api/v1/dm-requests",
        headers=a["headers"],
        json={"target_id": b["user"]["id"]},
    )
    assert r.status_code == 201, r.text
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert r.json()["requests"][0]["intro"] is None


def test_intro_blank_normalized_to_none(client, make_user):
    a = make_user("공백소개보낸이")
    b = make_user("공백소개받는이")
    r = client.post(
        "/api/v1/dm-requests",
        headers=a["headers"],
        json={"target_id": b["user"]["id"], "intro": "   "},
    )
    assert r.status_code == 201, r.text
    r = client.get("/api/v1/dm-requests/incoming", headers=b["headers"])
    assert r.json()["requests"][0]["intro"] is None
