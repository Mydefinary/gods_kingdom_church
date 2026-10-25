"""사용자 검색 + 본인 프로필 사진 API (세바스찬 contacts.py에서 연락처 기능을 뺀 나머지)."""
import asyncio

from fastapi import APIRouter, Depends, HTTPException, UploadFile
from fastapi.responses import Response
from sqlalchemy import func, select

from app.api.deps import SessionDep, SettingsDep, UserDep, get_redis
from app.ws.fanout import notify_user_updated
from app.domain.images import (
    ORIGINAL_MAX_BYTES,
    ORIGINAL_MAX_EDGE_PX,
    PHOTO_MAX_BYTES,
    downscale_if_large,
    is_image,
    media_type_for,
    normalize_ext,
)
from app.models import User
from app.storage import get_storage

users_router = APIRouter(prefix="/users", tags=["users"])


# ---------- 사용자 검색 ----------

@users_router.get("/search")
async def search_users(session: SessionDep, user: UserDep, q: str = ""):
    """이메일 정확 매칭 전용 검색.

    닉네임은 중복 가능하므로 친구추가/초대 검색 키는 이메일만 허용한다.
    결과에는 식별용으로 nickname을 함께 반환하되, 검색 키는 이메일(대소문자 무시).
    """
    q = q.strip()
    # 이메일 형식이 아니면(@ 없음) 검색하지 않음
    if "@" not in q or len(q) < 3:
        return {"users": []}

    stmt = (
        select(User)
        .where(
            func.lower(User.email) == q.lower(),
            User.is_bot.is_(False),
            User.id != user.id,
        )
        .limit(20)
    )
    rows = (await session.execute(stmt)).scalars().all()
    return {
        "users": [
            {
                "id": u.id,
                "nickname": u.nickname,
                "email": u.email,
                # 클라가 "바로 연결" vs "요청 보냄"을 분기할 수 있게 정책을 함께 반환.
                "allow_all_dm": u.allow_all_dm,
            }
            for u in rows
        ]
    }


# ---------- 본인 프로필 사진(아바타) ----------


def _storage_delete(storage, path: str) -> None:
    """best-effort 파일 삭제 — 백엔드(local/s3)에 위임."""
    try:
        storage.delete(path)
    except Exception:
        pass


async def _read_validated_image(
    file: UploadFile, *, max_bytes: int, too_large_msg: str
) -> tuple[bytes, str]:
    """업로드 이미지 검증 후 (바이트, 확장자) 반환. 다운스케일은 호출부에서."""
    if not is_image(file.filename, file.content_type):
        raise HTTPException(status_code=415, detail="이미지 파일만 업로드 가능합니다")
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="빈 파일입니다")
    if len(data) > max_bytes:
        raise HTTPException(status_code=413, detail=too_large_msg)
    return data, normalize_ext(file.filename)


async def _replace_user_file(storage, old_path: str | None, data: bytes, ext: str) -> str:
    """새 파일을 저장하고, 이전 파일은 best-effort 삭제(누적 금지). 새 경로 반환."""
    new_path = await asyncio.to_thread(storage.save, data, ext)
    if old_path and old_path != new_path:
        try:
            await asyncio.to_thread(_storage_delete, storage, old_path)
        except Exception:
            pass
    return new_path


@users_router.post("/me/photo/original")
async def upload_my_photo_original(
    file: UploadFile,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
):
    """본인 프로필 "원본" 사진 업로드 (multipart file='file').

    "크게 보기"에 사용. 표시본(crop)보다 큰 한도/해상도를 허용한다.
    교체 시 이전 원본 파일을 삭제(현재 1장만 보관, 누적 금지).
    """
    data, ext = await _read_validated_image(
        file, max_bytes=ORIGINAL_MAX_BYTES, too_large_msg="12MB 이하만 업로드 가능합니다"
    )
    data = downscale_if_large(data, ext, max_edge=ORIGINAL_MAX_EDGE_PX)

    storage = get_storage(settings)
    new_path = await _replace_user_file(storage, user.avatar_original_path, data, ext)
    user.avatar_original_path = new_path
    await session.commit()
    return {"avatar_original_url": f"/users/{user.id}/photo/original"}


@users_router.post("/me/photo")
async def upload_my_photo(
    file: UploadFile,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    """본인 프로필 "표시본"(원형 썸네일용 크롭) 업로드 (multipart file='file').

    검증: 이미지 MIME/확장자, 5MB 크기 상한(413), 해상도 상한(긴 변 1024px, Pillow 있을 때).
    교체 시 이전 표시본 파일을 삭제(현재 1장만 보관, 누적 금지).
    """
    data, ext = await _read_validated_image(
        file, max_bytes=PHOTO_MAX_BYTES, too_large_msg="5MB 이하만 업로드 가능합니다"
    )
    data = downscale_if_large(data, ext)

    storage = get_storage(settings)
    new_path = await _replace_user_file(storage, user.avatar_path, data, ext)
    user.avatar_path = new_path
    await session.commit()
    # 다른 기기에 프로필 사진 변경 실시간 반영.
    await notify_user_updated(redis, user.id, "photo")
    return {"avatar_url": f"/users/{user.id}/photo"}


@users_router.delete("/me/photo", status_code=204)
async def delete_my_photo(
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    """표시본·원본 모두 삭제(프로필 사진 제거)."""
    old_paths = [p for p in (user.avatar_path, user.avatar_original_path) if p]
    user.avatar_path = None
    user.avatar_original_path = None
    await session.commit()
    storage = get_storage(settings)
    for p in old_paths:
        try:
            await asyncio.to_thread(_storage_delete, storage, p)
        except Exception:
            pass
    # 다른 기기에 프로필 사진 삭제 실시간 반영.
    await notify_user_updated(redis, user.id, "photo")
    return None


@users_router.get("/me/photo")
async def get_my_photo(session: SessionDep, user: UserDep, settings: SettingsDep):
    if not user.avatar_path:
        raise HTTPException(status_code=404, detail="photo not found")
    data = await asyncio.to_thread(get_storage(settings).read, user.avatar_path)
    return Response(content=data, media_type=media_type_for(user.avatar_path))


@users_router.get("/me/photo/original")
async def get_my_photo_original(
    session: SessionDep, user: UserDep, settings: SettingsDep
):
    if not user.avatar_original_path:
        raise HTTPException(status_code=404, detail="photo not found")
    data = await asyncio.to_thread(get_storage(settings).read, user.avatar_original_path)
    return Response(content=data, media_type=media_type_for(user.avatar_original_path))


@users_router.get("/{user_id}/photo")
async def get_user_photo(
    user_id: str,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
):
    """다른 사용자의 프로필 표시본 (인증 필요). 본인은 /me/photo 사용 가능."""
    target = await session.get(User, user_id)
    if target is None or not target.avatar_path:
        raise HTTPException(status_code=404, detail="photo not found")
    data = await asyncio.to_thread(get_storage(settings).read, target.avatar_path)
    return Response(content=data, media_type=media_type_for(target.avatar_path))


@users_router.get("/{user_id}/photo/original")
async def get_user_photo_original(
    user_id: str,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
):
    """다른 사용자의 프로필 원본 (인증 필요)."""
    target = await session.get(User, user_id)
    if target is None or not target.avatar_original_path:
        raise HTTPException(status_code=404, detail="photo not found")
    data = await asyncio.to_thread(
        get_storage(settings).read, target.avatar_original_path
    )
    return Response(
        content=data, media_type=media_type_for(target.avatar_original_path)
    )

