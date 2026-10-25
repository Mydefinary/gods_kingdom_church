import asyncio
import io
import logging
import os

from fastapi import APIRouter, HTTPException, Request, UploadFile
from fastapi.responses import Response

from app.api.deps import SessionDep, SettingsDep, UserDep
from app.models import Attachment, ConversationMember, Message
from app.services.attachment_cleanup import used_bytes_visible
from app.storage import get_storage

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/attachments", tags=["attachments"])

MAX_UPLOAD_BYTES = 10 * 1024 * 1024
# multipart 경계·헤더 오버헤드 허용치. Content-Length는 파일 본문보다 항상 이만큼 크므로
# 사전 거부(413) 판정 시 이 여유를 더해 정상 크기 파일을 오탐 거부하지 않는다.
_MULTIPART_OVERHEAD = 64 * 1024
_READ_CHUNK = 1024 * 1024
# web-safe(브라우저·Anthropic API가 직접 소비 가능) 이미지 형식.
WEBSAFE_MIME = {"image/jpeg", "image/png", "image/gif", "image/webp"}
# iPhone 기본 HEIC/HEIF — 업로드는 허용하되 저장 시 JPEG로 변환한다.
HEIC_MIME = {"image/heic", "image/heif"}
ALLOWED_MIME = WEBSAFE_MIME | HEIC_MIME

_MIME_EXT = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/gif": ".gif",
    "image/webp": ".webp",
    "image/heic": ".heic",
    "image/heif": ".heic",
}


def _sniff_image_mime(data: bytes) -> str | None:
    """매직바이트로 실제 이미지 형식을 판별. 미지원/판별불가면 None.

    클라이언트가 Content-Type을 누락/오기(application/octet-stream)하더라도
    실제 바이트로 형식을 확정하기 위한 방어 로직.
    """
    if len(data) < 12:
        return None
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:4] in (b"GIF8",):
        return "image/gif"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    # ISO-BMFF(HEIF 계열): 4~8바이트가 'ftyp', 브랜드로 heic/heif 판별.
    if data[4:8] == b"ftyp":
        brand = data[8:12]
        if brand in (
            b"heic", b"heix", b"hevc", b"hevx", b"heim", b"heis",
            b"hevm", b"hevs", b"mif1", b"msf1", b"heif",
        ):
            return "image/heic"
    return None


def _heic_to_jpeg(data: bytes) -> bytes:
    """HEIC/HEIF 바이트를 JPEG로 변환. 실패 시 예외 전파(호출부에서 폴백)."""
    import pillow_heif
    from PIL import Image

    pillow_heif.register_heif_opener()
    img = Image.open(io.BytesIO(data))
    if img.mode not in ("RGB", "L"):
        img = img.convert("RGB")
    out = io.BytesIO()
    img.save(out, format="JPEG", quality=90)
    return out.getvalue()


async def _read_capped(file: UploadFile, cap: int) -> bytes:
    """업로드 본문을 chunk 단위로 읽되 누적이 cap을 넘으면 즉시 413(전체 적재 방지).

    기존 `await file.read()`는 1GB 본문도 통째로 메모리에 올렸다 — chunk로 읽으며
    상한 초과 즉시 중단해 메모리 폭주를 막는다.
    """
    chunks: list[bytes] = []
    total = 0
    while True:
        chunk = await file.read(_READ_CHUNK)
        if not chunk:
            break
        total += len(chunk)
        if total > cap:
            raise HTTPException(status_code=413, detail="10MB 이하만 업로드 가능")
        chunks.append(chunk)
    return b"".join(chunks)


@router.post("", status_code=201)
async def upload(
    file: UploadFile, request: Request,
    session: SessionDep, user: UserDep, settings: SettingsDep,
):
    # BL-68: Content-Length 사전 거부 — 본문을 읽기 전에 명백히 큰 업로드를 즉시 차단.
    # (multipart 오버헤드만큼 여유를 둔다. 헤더가 없거나 위조돼도 아래 chunk 상한이 최종 방어.)
    cl = request.headers.get("content-length")
    if cl is not None:
        try:
            if int(cl) > MAX_UPLOAD_BYTES + _MULTIPART_OVERHEAD:
                raise HTTPException(status_code=413, detail="10MB 이하만 업로드 가능")
        except ValueError:
            pass  # 파싱 불가한 Content-Length는 무시하고 chunk 상한에 위임

    data = await _read_capped(file, MAX_UPLOAD_BYTES)
    ct = (file.content_type or "").lower()

    # 실제 형식 판별: 신뢰 가능한 Content-Type이면 그대로, 아니면(누락/octet-stream/미지원)
    # 매직바이트로 확정. 매직바이트도 실패하면 web-safe Content-Type만 신뢰, 그 외 415.
    sniffed = _sniff_image_mime(data)
    if ct in ALLOWED_MIME:
        real_mime = ct if sniffed is None else sniffed
        # heic Content-Type이지만 매직바이트가 web-safe면 실제 형식을 신뢰.
    elif sniffed is not None:
        real_mime = sniffed
    elif ct in WEBSAFE_MIME:
        real_mime = ct
    else:
        raise HTTPException(status_code=415, detail="지원하지 않는 파일 형식")

    # 원본 크기 10MB 상한은 _read_capped(chunk 상한)에서 이미 강제됨.

    # HEIC/HEIF → JPEG 변환(413 통과 후). 변환 실패 시 원본이 web-safe면 원본 저장, 아니면 415.
    store_mime = real_mime
    if real_mime in HEIC_MIME:
        try:
            data = await asyncio.to_thread(_heic_to_jpeg, data)
            store_mime = "image/jpeg"
        except Exception:
            logger.warning("HEIC→JPEG 변환 실패", exc_info=True)
            if real_mime in WEBSAFE_MIME:
                store_mime = real_mime
            else:
                raise HTTPException(status_code=415, detail="이미지를 처리하지 못했어요")

    # 저장 용량 쿼터(사용자별, 0=무제한): hidden_at IS NULL 첨부만 집계(변환 후 크기 기준).
    quota_mb = settings.attachment_quota_mb_per_user
    quota_bytes = quota_mb * 1024 * 1024
    used = await used_bytes_visible(session, user.id)
    if quota_bytes > 0 and used + len(data) > quota_bytes:
        raise HTTPException(
            status_code=413,
            detail=(
                f"저장 용량 한도({quota_mb}MB)를 초과했어요. "
                "기존 첨부를 정리해 주세요."
            ),
        )

    ext = _MIME_EXT.get(store_mime) or os.path.splitext(file.filename or "")[1] or ".bin"
    storage = get_storage(settings)
    path = await asyncio.to_thread(storage.save, data, ext)
    attachment = Attachment(
        uploader_id=user.id, kind="image", storage_path=path,
        mime=store_mime, size=len(data), size_bytes=len(data),
    )
    session.add(attachment)
    await session.commit()
    return {"attachment_id": attachment.id, "mime": attachment.mime, "size": attachment.size}


@router.get("/{attachment_id}")
async def download(attachment_id: str, session: SessionDep, user: UserDep, settings: SettingsDep):
    attachment = await session.get(Attachment, attachment_id)
    if attachment is None:
        raise HTTPException(status_code=404)

    # IMP-05 소프트삭제: 숨김 처리된 첨부는 410 Gone으로 응답(파일은 남아 있으나 비표시).
    if attachment.hidden_at is not None:
        raise HTTPException(
            status_code=410,
            detail="이 첨부 파일은 저장 공간 정리로 숨겨졌어요. 관리자에게 문의해 주세요.",
        )

    # 권한: 업로더 본인, 또는 첨부가 달린 메시지의 대화 멤버
    if attachment.uploader_id != user.id:
        allowed = False
        if attachment.message_id:
            msg = await session.get(Message, attachment.message_id)
            if msg is not None:
                member = await session.get(ConversationMember, (msg.conversation_id, user.id))
                allowed = member is not None
        if not allowed:
            raise HTTPException(status_code=403)
    data = await asyncio.to_thread(get_storage(settings).read, attachment.storage_path)
    return Response(content=data, media_type=attachment.mime)

