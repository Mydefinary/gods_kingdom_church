"""사진 첨부 업로드 방어 로직 + 앨범 미리보기 단위 테스트.

- 매직바이트 형식 판별(_sniff_image_mime)
- Content-Type이 octet-stream이어도 실제 JPEG면 업로드 201
- HEIC/HEIF 지원(pillow_heif register 예외 없음)
- 앨범 미리보기 텍스트(_preview_text)
"""
import io

from app.api.attachments import _sniff_image_mime
from app.services.messages import _preview_text

# 최소 유효 매직바이트 샘플(형식 판별만 검사 — 실제 디코드는 무관).
_JPEG = b"\xff\xd8\xff\xe0\x00\x10JFIF" + b"\x00" * 8
_PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 16
_GIF = b"GIF89a" + b"\x00" * 12
_WEBP = b"RIFF\x00\x00\x00\x00WEBPVP8 " + b"\x00" * 4
_HEIC = b"\x00\x00\x00\x18ftypheic" + b"\x00" * 8


async def _db_set_plan(user_id: str, plan: str) -> None:
    from app.db import SessionLocal
    from app.models import User as UserModel

    async with SessionLocal() as session:
        user = await session.get(UserModel, user_id)
        user.plan = plan
        await session.commit()


# ─── 매직바이트 판별 ─────────────────────────────────────────────

def test_sniff_image_mime():
    assert _sniff_image_mime(_JPEG) == "image/jpeg"
    assert _sniff_image_mime(_PNG) == "image/png"
    assert _sniff_image_mime(_GIF) == "image/gif"
    assert _sniff_image_mime(_WEBP) == "image/webp"
    assert _sniff_image_mime(_HEIC) == "image/heic"
    assert _sniff_image_mime(b"not an image at all") is None
    assert _sniff_image_mime(b"short") is None


# ─── octet-stream 이어도 실제 JPEG면 통과 ────────────────────────

def test_octet_stream_jpeg_upload_ok(client, make_user):
    u = make_user()
    client.portal.call(_db_set_plan, u["user"]["id"], "family")
    files = {"file": ("photo", io.BytesIO(_JPEG + b"0" * 64), "application/octet-stream")}
    r = client.post("/api/v1/attachments", headers=u["headers"], files=files)
    assert r.status_code == 201, r.text
    assert r.json()["mime"] == "image/jpeg"


def test_no_content_type_png_upload_ok(client, make_user):
    u = make_user()
    client.portal.call(_db_set_plan, u["user"]["id"], "family")
    # content_type 누락 → 매직바이트로 png 판별.
    files = {"file": ("blob", io.BytesIO(_PNG + b"0" * 64), "")}
    r = client.post("/api/v1/attachments", headers=u["headers"], files=files)
    assert r.status_code == 201, r.text
    assert r.json()["mime"] == "image/png"


def test_non_image_octet_stream_rejected_415(client, make_user):
    u = make_user()
    client.portal.call(_db_set_plan, u["user"]["id"], "family")
    files = {"file": ("f.bin", io.BytesIO(b"%PDF-1.4 not an image"), "application/octet-stream")}
    r = client.post("/api/v1/attachments", headers=u["headers"], files=files)
    assert r.status_code == 415, r.text


# ─── HEIC 라이브러리 로드 정상 ───────────────────────────────────

def test_pillow_heif_register_no_error():
    import pillow_heif

    # register_heif_opener()가 예외 없이 동작해야 함(휠 설치 확인).
    pillow_heif.register_heif_opener()


def _make_heic() -> bytes:
    import pillow_heif
    from PIL import Image

    pillow_heif.register_heif_opener()
    img = Image.new("RGB", (32, 32), (200, 100, 50))
    buf = io.BytesIO()
    img.save(buf, format="HEIF", quality=80)
    return buf.getvalue()


def test_heic_upload_converts_to_jpeg(client, make_user):
    u = make_user()
    client.portal.call(_db_set_plan, u["user"]["id"], "family")
    heic = _make_heic()
    assert _sniff_image_mime(heic) == "image/heic"
    files = {"file": ("IMG_0001.HEIC", io.BytesIO(heic), "image/heic")}
    r = client.post("/api/v1/attachments", headers=u["headers"], files=files)
    assert r.status_code == 201, r.text
    # 저장 mime은 JPEG로 변환되어 기록.
    assert r.json()["mime"] == "image/jpeg"


# ─── 앨범 미리보기 텍스트 ────────────────────────────────────────

def test_preview_text_album():
    assert _preview_text({"type": "album", "attachment_ids": ["a", "b", "c"]}) == "📷 사진 3장"
    assert _preview_text({"type": "album", "attachment_ids": []}) == "📷 사진"
    assert _preview_text({"type": "album"}) == "📷 사진"
    # 기존 단일 이미지·텍스트 회귀 없음
    assert _preview_text({"type": "image"}) == "📷 사진"
    assert _preview_text({"type": "text", "text": "안녕"}) == "안녕"
