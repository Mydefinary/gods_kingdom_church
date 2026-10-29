"""이메일+비밀번호 가입 → 로그인 → 승인 대기 → 관리자 승인 전 과정(E2E, sqlite+fakeredis).

결정(2026-10-30): 이메일 미인증(email_verified=false)이어도 로그인은 허용한다.
권한은 가입 승인(approval_status)이 가르며, 승인 전에는 방문자 권한이라 교인 기능 API가 403이다.
데모 서버는 TURNSTILE_SECRET·RESEND_API_KEY가 비어 있어 봇 검증은 스킵, 인증 메일은 no-op이다
(conftest가 같은 조건을 고정한다).
"""
import logging
import os


def _register(client, email, nickname="새가족", password="password123"):
    return client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": password, "nickname": nickname},
    )


def _login(client, email, password="password123"):
    return client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": password, "device": {"platform": "web"}},
    )


def test_signup_to_approval_full_path(client, admin_user):
    email = f"flow-{os.urandom(3).hex()}@example.com"

    # 1) 가입 — 201, pending, 미인증
    r = _register(client, email, nickname="김새가족")
    assert r.status_code == 201, r.text
    body = r.json()
    user = body["user"]
    assert user["approval_status"] == "pending"
    assert user["email_verified"] is False
    assert user["member_id"] is None
    assert user["nickname"] == "김새가족"
    assert body["bot_conversation_id"]
    uid = user["id"]

    # 2) 미인증이어도 로그인 가능
    r = _login(client, email)
    assert r.status_code == 200, r.text
    login = r.json()
    assert login["access_token"] and login["refresh_token"] and login["device_id"]
    assert login["user"]["email_verified"] is False
    headers = {"Authorization": f"Bearer {login['access_token']}"}

    # 3) /auth/me — pending · visitor · 정회원 아님
    me = client.get("/api/v1/auth/me", headers=headers).json()
    assert me["approval_status"] == "pending"
    assert me["roles"] == ["visitor"]
    assert me["is_full_member"] is False
    assert me["is_admin"] is False

    # 4) 승인 전용 API는 403
    assert client.get("/api/v1/conversations", headers=headers).status_code == 403
    assert client.get("/api/v1/prayers", headers=headers).status_code == 403
    assert client.get("/api/v1/members", headers=headers).status_code == 403
    assert client.get("/api/v1/members/pending", headers=headers).status_code == 403

    # 5) 관리자 대기 목록에 보임(sysadmin은 이메일 전체)
    items = client.get("/api/v1/members/pending", headers=admin_user["headers"]).json()["items"]
    row = next(i for i in items if i["id"] == uid)
    assert row["nickname"] == "김새가족"
    assert row["email"] == email
    assert set(row) == {"id", "user_id", "nickname", "email", "created_at"}

    # 6) 관리자 승인 → approved + 교인 행
    r = client.post(f"/api/v1/members/{uid}/approve", headers=admin_user["headers"], json={})
    assert r.status_code == 200, r.text
    assert r.json()["approval_status"] == "approved"
    member_id = r.json()["member_id"]
    assert member_id

    me = client.get("/api/v1/auth/me", headers=headers).json()
    assert me["approval_status"] == "approved"
    assert me["member_id"] == member_id
    assert me["roles"] == ["member"]
    mm = client.get("/api/v1/members/me", headers=headers).json()
    assert mm["member"]["id"] == member_id
    assert mm["member"]["name"] == "김새가족"  # nickname = 교회에서 부르는 이름

    # 승인 후 교인 기능 통과, 대기 목록에서 빠짐
    assert client.get("/api/v1/conversations", headers=headers).status_code == 200
    items = client.get("/api/v1/members/pending", headers=admin_user["headers"]).json()["items"]
    assert all(i["id"] != uid for i in items)


def test_pending_list_masks_email_for_pastor(client, make_user):
    pastor = make_user("목사님", roles=["member", "pastor"])
    email = f"mask-{os.urandom(3).hex()}@example.com"
    uid = _register(client, email).json()["user"]["id"]

    items = client.get("/api/v1/members/pending", headers=pastor["headers"]).json()["items"]
    row = next(i for i in items if i["id"] == uid)
    assert row["email"] == "m***@example.com"


def test_pending_list_forbidden_for_plain_member(client, make_user):
    u = make_user()
    assert client.get("/api/v1/members/pending", headers=u["headers"]).status_code == 403


def test_pending_list_requires_login(client):
    assert client.get("/api/v1/members/pending").status_code == 401


def test_register_log_has_no_pii(client, caplog):
    """가입 로그에는 이메일·이름·비밀번호를 남기지 않는다(데이터 최소화)."""
    email = f"pii-{os.urandom(3).hex()}@example.com"
    with caplog.at_level(logging.INFO, logger="app.api.auth"):
        r = _register(client, email, nickname="개인정보", password="secretpass99")
    assert r.status_code == 201
    text = "\n".join(rec.getMessage() for rec in caplog.records if rec.name == "app.api.auth")
    assert "register user_id=" in text
    for needle in (email, email[:4], "개인정보", "secretpass99"):
        assert needle not in text


def test_rejected_user_can_login_but_stays_visitor(client, admin_user):
    email = f"rej-{os.urandom(3).hex()}@example.com"
    uid = _register(client, email).json()["user"]["id"]
    r = client.post(f"/api/v1/members/{uid}/reject", headers=admin_user["headers"])
    assert r.json()["approval_status"] == "rejected"

    login = _login(client, email).json()
    headers = {"Authorization": f"Bearer {login['access_token']}"}
    me = client.get("/api/v1/auth/me", headers=headers).json()
    assert me["approval_status"] == "rejected"
    assert me["roles"] == ["visitor"]
    assert client.get("/api/v1/conversations", headers=headers).status_code == 403
