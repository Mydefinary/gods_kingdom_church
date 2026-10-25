"""BL-47: 웹 refresh 토큰 HttpOnly 쿠키(XSS 방어) 테스트.

use_cookie=true 로그인/리프레시는 refresh 토큰을 Set-Cookie(HttpOnly)로 발급하고
응답 body에서 제외한다. 쿠키로 리프레시·회전·로그아웃 삭제가 동작하며,
body 방식(모바일)은 완전 회귀 유지된다.

conftest가 REFRESH_COOKIE_SECURE=false / REFRESH_COOKIE_DOMAIN="" 로 두어
TestClient(http://testserver)의 쿠키 jar가 쿠키를 저장·전송할 수 있다.
"""

import os

COOKIE = "church_rt"


def _register(client, nickname="쿠키유저"):
    email = f"cookie{os.urandom(4).hex()}@example.com"
    r = client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "password": "password123",
            "nickname": nickname,
        },
    )
    assert r.status_code == 201, r.text
    return email


def _cookie_login(client, email):
    return client.post(
        "/api/v1/auth/login",
        json={
            "email": email,
            "password": "password123",
            "device": {"platform": "web"},
            "use_cookie": True,
        },
    )


def test_login_use_cookie_sets_httponly_and_no_body_token(client):
    client.cookies.clear()
    email = _register(client)
    r = _cookie_login(client, email)
    assert r.status_code == 200, r.text
    body = r.json()
    # body에는 refresh_token이 없어야 한다(쿠키로만 전달).
    assert "refresh_token" not in body
    assert body["access_token"]
    # Set-Cookie 헤더에 HttpOnly famulus_rt.
    setck = r.headers.get("set-cookie", "")
    assert COOKIE in setck
    assert "HttpOnly" in setck
    # 쿠키 jar에 저장됐다.
    assert client.cookies.get(COOKIE)
    client.cookies.clear()


def test_login_body_still_returns_token(client):
    """회귀: use_cookie 없으면 기존처럼 body에 refresh_token, Set-Cookie 없음."""
    client.cookies.clear()
    email = _register(client)
    r = client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": "password123", "device": {"platform": "test"}},
    )
    assert r.status_code == 200
    body = r.json()
    assert body["refresh_token"]
    assert COOKIE not in r.headers.get("set-cookie", "")
    client.cookies.clear()


def test_refresh_via_cookie(client):
    client.cookies.clear()
    email = _register(client)
    assert _cookie_login(client, email).status_code == 200
    old_cookie = client.cookies.get(COOKIE)
    assert old_cookie
    # body에 refresh_token 없이 쿠키만으로 리프레시.
    r = client.post("/api/v1/auth/refresh", json={"use_cookie": True})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["access_token"]
    assert "refresh_token" not in body
    # 쿠키가 회전(값 변경)됐다.
    new_cookie = client.cookies.get(COOKIE)
    assert new_cookie and new_cookie != old_cookie
    client.cookies.clear()


def test_refresh_cookie_rotation_invalidates_old(client):
    client.cookies.clear()
    email = _register(client)
    assert _cookie_login(client, email).status_code == 200
    old_cookie = client.cookies.get(COOKIE)
    # 쿠키로 리프레시(회전).
    assert client.post("/api/v1/auth/refresh", json={"use_cookie": True}).status_code == 200
    # 이전 쿠키 값은 무효 — body로 직접 제시해도 401.
    client.cookies.clear()
    r = client.post("/api/v1/auth/refresh", json={"refresh_token": old_cookie})
    assert r.status_code == 401
    client.cookies.clear()


def test_logout_clears_cookie_and_invalidates(client):
    client.cookies.clear()
    email = _register(client)
    assert _cookie_login(client, email).status_code == 200
    token = client.cookies.get(COOKIE)
    assert token
    r = client.post("/api/v1/auth/logout")
    assert r.status_code == 200
    # Set-Cookie로 삭제 지시(Max-Age=0).
    setck = r.headers.get("set-cookie", "")
    assert COOKIE in setck
    assert "Max-Age=0" in setck or "max-age=0" in setck
    # 서버 세션도 폐기 — 이전 토큰으로 리프레시 불가.
    client.cookies.clear()
    r = client.post("/api/v1/auth/refresh", json={"refresh_token": token})
    assert r.status_code == 401
    client.cookies.clear()


def test_refresh_body_still_works(client, make_user):
    """회귀: 모바일 body refresh_token 방식은 그대로 동작(쿠키 없음)."""
    client.cookies.clear()
    u = make_user()
    r = client.post("/api/v1/auth/refresh", json={"refresh_token": u["refresh_token"]})
    assert r.status_code == 200
    body = r.json()
    assert body["refresh_token"]
    assert COOKIE not in r.headers.get("set-cookie", "")
    client.cookies.clear()


def test_refresh_missing_token_401(client):
    """쿠키도 body도 없으면 401(빈 요청)."""
    client.cookies.clear()
    r = client.post("/api/v1/auth/refresh", json={"use_cookie": True})
    assert r.status_code == 401
    client.cookies.clear()
