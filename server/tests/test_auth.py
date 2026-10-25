def test_register_starts_pending_without_invite(client):
    """초대코드 게이트 대신 가입 승인 큐: 가입은 열려 있고 pending(방문자 권한)으로 시작."""
    r = client.post(
        "/api/v1/auth/register",
        json={"email": "newcomer@example.com", "password": "password123", "nickname": "새가족"},
    )
    assert r.status_code == 201, r.text
    assert r.json()["user"]["approval_status"] == "pending"
    assert r.json()["user"]["member_id"] is None


def test_register_login_me(client, make_user):
    u = make_user("김하나")
    assert u["bot_conversation_id"]

    r = client.get("/api/v1/me", headers=u["headers"])
    assert r.status_code == 200
    assert r.json()["nickname"] == "김하나"


def test_duplicate_email_rejected(client, make_user):
    u = make_user()
    r = client.post(
        "/api/v1/auth/register",
        json={"email": u["email"], "password": "password123", "nickname": "중복"},
    )
    assert r.status_code == 409


def test_wrong_password_rejected(client, make_user):
    u = make_user()
    r = client.post(
        "/api/v1/auth/login",
        json={"email": u["email"], "password": "wrong-password", "device": {"platform": "test"}},
    )
    assert r.status_code == 401


def test_invalid_token_rejected(client):
    r = client.get("/api/v1/me", headers={"Authorization": "Bearer not-a-jwt"})
    assert r.status_code == 401


def test_register_default_timezone(client, make_user):
    """timezone 미지정 가입 시 모델 기본값(Asia/Seoul)."""
    u = make_user("기본존")
    assert u["user"]["timezone"] == "Asia/Seoul"


def test_register_with_timezone(client):
    """가입 요청의 timezone이 저장되어 /me·login 응답에 반영된다."""
    email = f"tzuser-{__import__('os').urandom(3).hex()}@example.com"
    r = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "password123", "nickname": "도쿄존", "timezone": "Asia/Tokyo"},
    )
    assert r.status_code == 201, r.text
    assert r.json()["user"]["timezone"] == "Asia/Tokyo"

    r = client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": "password123", "device": {"platform": "test"}},
    )
    assert r.status_code == 200
    assert r.json()["user"]["timezone"] == "Asia/Tokyo"


def test_register_invalid_timezone_rejected(client):
    """유효하지 않은 IANA 타임존은 422."""
    email = f"badtz-{__import__('os').urandom(3).hex()}@example.com"
    r = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "password123", "nickname": "엉터리존", "timezone": "Mars/Olympus"},
    )
    assert r.status_code == 422


def test_patch_me_timezone(client, make_user):
    """PATCH /me 로 타임존 변경이 저장된다."""
    u = make_user("변경존")
    r = client.patch(
        "/api/v1/me", json={"timezone": "America/New_York"}, headers=u["headers"]
    )
    assert r.status_code == 200, r.text
    assert r.json()["timezone"] == "America/New_York"

    r = client.get("/api/v1/me", headers=u["headers"])
    assert r.json()["timezone"] == "America/New_York"


def test_patch_me_invalid_timezone_rejected(client, make_user):
    """PATCH /me 의 유효하지 않은 타임존은 422."""
    u = make_user("거부존")
    r = client.patch(
        "/api/v1/me", json={"timezone": "Nowhere/Void"}, headers=u["headers"]
    )
    assert r.status_code == 422



def test_refresh_rotation(client, make_user):
    u = make_user()
    r = client.post("/api/v1/auth/refresh", json={"refresh_token": u["refresh_token"]})
    assert r.status_code == 200
    new_refresh = r.json()["refresh_token"]
    assert new_refresh != u["refresh_token"]

    # 이전 토큰은 rotation 후 즉시 무효
    r = client.post("/api/v1/auth/refresh", json={"refresh_token": u["refresh_token"]})
    assert r.status_code == 401

    r = client.post("/api/v1/auth/refresh", json={"refresh_token": new_refresh})
    assert r.status_code == 200
