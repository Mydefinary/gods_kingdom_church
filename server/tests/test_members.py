"""교인 명부·가입 승인 큐·역할 검사 + 앱 프로필 계약(approval_status/roles/is_full_member) 고정."""
import pytest

PROFILE_KEYS = {"approval_status", "roles", "is_full_member"}


# ---------- 앱 프로필 계약 ----------

@pytest.mark.parametrize("path", ["/api/v1/me", "/api/v1/auth/me"])
def test_profile_contract_for_new_signup(client, make_user, path):
    """신규 가입 = approval_status pending · roles ["visitor"] · is_full_member False."""
    u = make_user(approved=False)
    r = client.get(path, headers=u["headers"])
    assert r.status_code == 200, r.text
    body = r.json()
    assert PROFILE_KEYS <= body.keys()
    assert body["approval_status"] == "pending"
    assert body["roles"] == ["visitor"]
    assert body["is_full_member"] is False


def test_profile_contract_for_approved_full_member(client, make_user):
    u = make_user(roles=["member", "deacon"], full_member=True)
    body = client.get("/api/v1/me", headers=u["headers"]).json()
    assert body["approval_status"] == "approved"
    assert body["roles"] == ["deacon", "member"]
    assert body["is_full_member"] is True


# ---------- 승인 큐 ----------

def test_pending_user_blocked_from_messenger_and_member_apis(client, make_user):
    u = make_user(approved=False)
    assert client.get("/api/v1/conversations", headers=u["headers"]).status_code == 403
    assert client.get("/api/v1/prayers", headers=u["headers"]).status_code == 403
    assert client.get("/api/v1/members", headers=u["headers"]).status_code == 403


def test_bootstrap_admin_is_sysadmin(client, admin_user):
    body = client.get("/api/v1/me", headers=admin_user["headers"]).json()
    assert body["approval_status"] == "approved"
    assert "sysadmin" in body["roles"]
    assert body["is_admin"] is True


def test_admin_approves_via_alias_endpoint(client, make_user, admin_user):
    u = make_user(approved=False)
    uid = u["user"]["id"]
    q = client.get("/api/v1/members/signup-queue", headers=admin_user["headers"]).json()["items"]
    assert any(i["user_id"] == uid for i in q)

    r = client.post(f"/api/v1/members/{uid}/approve", headers=admin_user["headers"],
                    json={"name": "홍길동", "roles": ["member", "leader"]})
    assert r.status_code == 200, r.text
    assert r.json()["approval_status"] == "approved"

    body = client.get("/api/v1/me", headers=u["headers"]).json()
    assert body["approval_status"] == "approved"
    assert body["roles"] == ["leader", "member"]
    # 승인 후 교인 기능 사용 가능
    assert client.get("/api/v1/prayers", headers=u["headers"]).status_code == 200
    # 감사 로그 기록
    logs = client.get("/api/v1/audit", headers=admin_user["headers"]).json()["items"]
    assert any(log["action"] == "signup.approve" and log["target_id"] == uid for log in logs)


def test_admin_rejects(client, make_user, admin_user):
    u = make_user(approved=False)
    r = client.post(f"/api/v1/members/{u['user']['id']}/reject", headers=admin_user["headers"])
    assert r.status_code == 200, r.text
    assert client.get("/api/v1/me", headers=u["headers"]).json()["approval_status"] == "rejected"


def test_plain_member_cannot_approve(client, make_user):
    member = make_user()
    target = make_user(approved=False)
    r = client.post(f"/api/v1/members/{target['user']['id']}/approve",
                    headers=member["headers"], json={})
    assert r.status_code == 403


def test_pastor_cannot_grant_sysadmin(client, make_user):
    pastor = make_user(roles=["member", "pastor"])
    target = make_user(approved=False)
    r = client.post(f"/api/v1/members/{target['user']['id']}/approve",
                    headers=pastor["headers"], json={"roles": ["sysadmin"]})
    assert r.status_code == 403


def test_require_roles_rejects_unknown_code():
    from app.api.deps import require_roles

    with pytest.raises(ValueError):
        require_roles("bishop")


# ---------- 모듈 골격 엔드포인트 ----------

def test_public_module_lists_open_without_login(client):
    assert client.get("/api/v1/bulletins").status_code == 200
    assert client.get("/api/v1/church-events").status_code == 200
    assert client.get("/api/v1/church-events/timeline").status_code == 200


def test_member_module_lists(client, make_user):
    u = make_user()
    h = u["headers"]
    assert client.get("/api/v1/prayers", headers=h).status_code == 200
    assert client.get("/api/v1/cell-groups", headers=h).status_code == 200
    # 공동의회는 정회원만
    assert client.get("/api/v1/assemblies", headers=h).status_code == 403
    full = make_user(full_member=True)
    assert client.get("/api/v1/assemblies", headers=full["headers"]).status_code == 200
    # 미러·AI 문서는 시스템 관리자만
    assert client.get("/api/v1/mirror/status", headers=h).status_code == 403
    assert client.post("/api/v1/ai-admin/ask", headers=h).status_code == 501


def test_sysadmin_module_endpoints(client, admin_user):
    h = admin_user["headers"]
    r = client.get("/api/v1/mirror/status", headers=h)
    assert r.status_code == 200
    assert r.json()["pending"] == 0
    assert client.get("/api/v1/ai-admin", headers=h).status_code == 200
    assert client.get("/api/v1/members", headers=h).status_code == 200


def test_health_endpoints(client):
    assert client.get("/healthz").json() == {"ok": True}
    assert client.get("/api/v1/health").json()["ok"] is True
