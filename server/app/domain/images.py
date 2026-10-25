"""이미지 업로드 검증/정규화 유틸 — 프로필·아바타 등에서 공유.

- MIME/확장자 기반 이미지 여부 판정
- 바이트 길이 상한 검증(413)
- 해상도 상한 보장: Pillow가 설치돼 있으면 긴 변 기준으로 다운스케일하고,
  없으면(런타임에 미설치) 바이트는 그대로 두되 예외를 던지지 않는다.
  (클라이언트가 이미 ~1024px로 리사이즈하므로 서버는 best-effort 가드.)
"""
from __future__ import annotations

import io
import os

# 업로드 한도(바이트). 표시본(원형 썸네일)은 5MB로 제한.
PHOTO_MAX_BYTES = 5 * 1024 * 1024  # 5 MB
# 해상도 상한(긴 변, px). 이보다 크면 다운스케일(Pillow 있을 때).
MAX_EDGE_PX = 1024

# 원본 사진은 "크게 보기"에서 전체를 보여주므로 더 큰 한도를 허용.
ORIGINAL_MAX_BYTES = 12 * 1024 * 1024  # 12 MB
ORIGINAL_MAX_EDGE_PX = 2048

_VALID_EXTS = {".jpg", ".jpeg", ".png", ".gif", ".webp"}
_MIME_MAP = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".gif": "image/gif",
    ".webp": "image/webp",
}


def is_image(filename: str | None, content_type: str | None) -> bool:
    """content_type이 image/* 이거나 확장자가 이미지면 True."""
    if content_type and content_type.startswith("image/"):
        return True
    ext = os.path.splitext(filename or "")[1].lower()
    return ext in _VALID_EXTS


def normalize_ext(filename: str | None) -> str:
    """저장용 확장자 — 이미지 확장자가 없으면 .jpg."""
    ext = os.path.splitext(filename or "")[1].lower()
    return ext if ext in _VALID_EXTS else ".jpg"


def media_type_for(path: str) -> str:
    ext = os.path.splitext(path)[1].lower()
    return _MIME_MAP.get(ext, "image/jpeg")


def downscale_if_large(data: bytes, ext: str, max_edge: int = MAX_EDGE_PX) -> bytes:
    """긴 변이 max_edge보다 크면 비율 유지로 축소. Pillow 미설치 시 원본 그대로.

    반환 바이트의 확장자는 입력 ext를 따른다(가능한 포맷일 때). 변환 실패 시 원본.
    """
    try:
        from PIL import Image  # type: ignore
    except Exception:
        return data  # Pillow 없으면 그대로 (클라가 이미 축소)

    try:
        with Image.open(io.BytesIO(data)) as im:
            im.load()
            w, h = im.size
            longest = max(w, h)
            if longest <= max_edge:
                return data
            scale = max_edge / float(longest)
            new_size = (max(1, int(w * scale)), max(1, int(h * scale)))
            resized = im.resize(new_size, Image.LANCZOS)

            fmt = {
                ".jpg": "JPEG",
                ".jpeg": "JPEG",
                ".png": "PNG",
                ".webp": "WEBP",
                ".gif": "GIF",
            }.get(ext.lower(), "JPEG")
            if fmt == "JPEG" and resized.mode not in ("RGB", "L"):
                resized = resized.convert("RGB")
            out = io.BytesIO()
            resized.save(out, format=fmt)
            return out.getvalue()
    except Exception:
        return data  # 디코딩 실패(손상/비이미지)면 원본 유지 — 검증은 호출부 책임
