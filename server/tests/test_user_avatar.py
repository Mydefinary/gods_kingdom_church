"""본인 프로필 사진(아바타) 업로드/조회/삭제 테스트.

커버:
- POST /users/me/photo → 200, avatar_url 존재
- GET /users/me/photo → 200 + 바이트
- GET /me 응답에 avatar_url 포함(업로드 후 not None, 미업로드 시 None)
- GET /users/{id}/photo → 200(타인도 인증되면 조회 가능)
- 사진 없는 사용자 GET → 404
- 비이미지 업로드 → 415
- 용량 초과(5MB+1) → 413
- 빈 파일 → 400
- 삭제 후 GET → 404
- 덮어쓰기: 두 번 업로드해도 조회 가능
"""

_JPEG_STUB = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00"
_PNG_STUB = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"


def _upload(client, u, data=_JPEG_STUB, filename="me.jpg", content_type="image/jpeg"):
    return client.post(
        "/api/v1/users/me/photo",
        headers=u["headers"],
        files={"file": (filename, data, content_type)},
    )


def _upload_original(
    client, u, data=_JPEG_STUB, filename="me.jpg", content_type="image/jpeg"
):
    return client.post(
        "/api/v1/users/me/photo/original",
        headers=u["headers"],
        files={"file": (filename, data, content_type)},
    )


def test_upload_returns_avatar_url(client, make_user):
    u = make_user()
    r = _upload(client, u)
    assert r.status_code == 200, r.text
    assert r.json()["avatar_url"] == f"/users/{u['user']['id']}/photo"


def test_get_my_photo_bytes(client, make_user):
    u = make_user()
    _upload(client, u, data=_JPEG_STUB + b"\x00" * 30)
    r = client.get("/api/v1/users/me/photo", headers=u["headers"])
    assert r.status_code == 200, r.text
    assert len(r.content) > 0


def test_me_includes_avatar_url(client, make_user):
    u = make_user()
    # 업로드 전: None
    r0 = client.get("/api/v1/me", headers=u["headers"])
    assert r0.status_code == 200
    assert "avatar_url" in r0.json()
    assert r0.json()["avatar_url"] is None

    _upload(client, u)
    r1 = client.get("/api/v1/me", headers=u["headers"])
    assert r1.json()["avatar_url"] == f"/users/{u['user']['id']}/photo"


def test_get_other_user_photo(client, make_user):
    u1 = make_user()
    u2 = make_user()
    _upload(client, u1)
    # u2가 u1의 사진을 조회(인증된 사용자면 허용)
    r = client.get(f"/api/v1/users/{u1['user']['id']}/photo", headers=u2["headers"])
    assert r.status_code == 200
    assert len(r.content) > 0


def test_get_no_photo_404(client, make_user):
    u = make_user()
    r = client.get("/api/v1/users/me/photo", headers=u["headers"])
    assert r.status_code == 404


def test_upload_non_image_415(client, make_user):
    u = make_user()
    r = client.post(
        "/api/v1/users/me/photo",
        headers=u["headers"],
        files={"file": ("doc.txt", b"hello", "text/plain")},
    )
    assert r.status_code == 415


def test_upload_too_large_413(client, make_user):
    u = make_user()
    big = _JPEG_STUB + b"\x00" * (5 * 1024 * 1024 + 1)
    r = _upload(client, u, data=big)
    assert r.status_code == 413


def test_upload_empty_400(client, make_user):
    u = make_user()
    r = _upload(client, u, data=b"")
    assert r.status_code == 400


def test_delete_photo(client, make_user):
    u = make_user()
    _upload(client, u)
    r = client.delete("/api/v1/users/me/photo", headers=u["headers"])
    assert r.status_code == 204
    r2 = client.get("/api/v1/users/me/photo", headers=u["headers"])
    assert r2.status_code == 404
    # /me 의 avatar_url도 None으로
    assert client.get("/api/v1/me", headers=u["headers"]).json()["avatar_url"] is None


def test_overwrite_photo(client, make_user):
    u = make_user()
    r1 = _upload(client, u, data=_JPEG_STUB + b"\x01")
    assert r1.status_code == 200
    r2 = _upload(client, u, data=_PNG_STUB + b"\x02", filename="new.png",
                 content_type="image/png")
    assert r2.status_code == 200
    r = client.get("/api/v1/users/me/photo", headers=u["headers"])
    assert r.status_code == 200
    assert len(r.content) > 0


# ---------- 원본(avatar_original) ----------


def test_upload_original_returns_url(client, make_user):
    u = make_user()
    r = _upload_original(client, u)
    assert r.status_code == 200, r.text
    assert r.json()["avatar_original_url"] == f"/users/{u['user']['id']}/photo/original"


def test_get_my_original_bytes(client, make_user):
    u = make_user()
    _upload_original(client, u, data=_JPEG_STUB + b"\x00" * 50)
    r = client.get("/api/v1/users/me/photo/original", headers=u["headers"])
    assert r.status_code == 200, r.text
    assert len(r.content) > 0


def test_me_includes_avatar_original_url(client, make_user):
    u = make_user()
    r0 = client.get("/api/v1/me", headers=u["headers"])
    assert r0.status_code == 200
    assert "avatar_original_url" in r0.json()
    assert r0.json()["avatar_original_url"] is None

    _upload_original(client, u)
    r1 = client.get("/api/v1/me", headers=u["headers"])
    assert r1.json()["avatar_original_url"] == f"/users/{u['user']['id']}/photo/original"


def test_get_other_user_original(client, make_user):
    u1 = make_user()
    u2 = make_user()
    _upload_original(client, u1)
    r = client.get(
        f"/api/v1/users/{u1['user']['id']}/photo/original", headers=u2["headers"]
    )
    assert r.status_code == 200
    assert len(r.content) > 0


def test_get_no_original_404(client, make_user):
    u = make_user()
    r = client.get("/api/v1/users/me/photo/original", headers=u["headers"])
    assert r.status_code == 404


def test_upload_original_non_image_415(client, make_user):
    u = make_user()
    r = client.post(
        "/api/v1/users/me/photo/original",
        headers=u["headers"],
        files={"file": ("doc.txt", b"hello", "text/plain")},
    )
    assert r.status_code == 415


def test_upload_original_too_large_413(client, make_user):
    u = make_user()
    # 표시본 한도(5MB)는 넘되 원본 한도(12MB)는 넘기는 크기로 413 유발.
    big = _JPEG_STUB + b"\x00" * (12 * 1024 * 1024 + 1)
    r = _upload_original(client, u, data=big)
    assert r.status_code == 413


def test_upload_original_allows_above_display_limit(client, make_user):
    u = make_user()
    # 표시본 한도(5MB)는 초과하지만 원본 한도(12MB) 이내 → 원본 업로드는 허용.
    mid = _JPEG_STUB + b"\x00" * (6 * 1024 * 1024)
    r = _upload_original(client, u, data=mid)
    assert r.status_code == 200, r.text


def test_overwrite_original(client, make_user):
    u = make_user()
    assert _upload_original(client, u, data=_JPEG_STUB + b"\x01").status_code == 200
    assert (
        _upload_original(
            client, u, data=_PNG_STUB + b"\x02", filename="n.png",
            content_type="image/png",
        ).status_code
        == 200
    )
    r = client.get("/api/v1/users/me/photo/original", headers=u["headers"])
    assert r.status_code == 200
    assert len(r.content) > 0


def test_delete_removes_both_display_and_original(client, make_user):
    u = make_user()
    _upload(client, u)
    _upload_original(client, u)
    r = client.delete("/api/v1/users/me/photo", headers=u["headers"])
    assert r.status_code == 204
    assert client.get("/api/v1/users/me/photo", headers=u["headers"]).status_code == 404
    assert (
        client.get("/api/v1/users/me/photo/original", headers=u["headers"]).status_code
        == 404
    )
    me = client.get("/api/v1/me", headers=u["headers"]).json()
    assert me["avatar_url"] is None
    assert me["avatar_original_url"] is None
