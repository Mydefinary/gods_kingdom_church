from typing import Annotated

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.jwt import TokenError, decode_access_token
from app.config import Settings, get_settings
from app.db import get_session
from app.models import User
from app.modules.members.models import ROLE_CODES
from app.modules.members.service import get_user_roles

_bearer = HTTPBearer(auto_error=False)


async def get_current_user(
    creds: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_settings)],
) -> User:
    if creds is None:
        raise HTTPException(status_code=401, detail="missing token")
    try:
        user_id = decode_access_token(creds.credentials, settings)
    except TokenError:
        raise HTTPException(status_code=401, detail="invalid token")
    user = await session.get(User, user_id)
    if user is None or user.is_bot:
        raise HTTPException(status_code=401, detail="unknown user")
    return user


async def get_optional_user(
    creds: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
    session: Annotated[AsyncSession, Depends(get_session)],
    settings: Annotated[Settings, Depends(get_settings)],
) -> User | None:
    """토큰이 있으면 사용자, 없거나 무효면 None (공개 엔드포인트용 — 비로그인 허용)."""
    if creds is None:
        return None
    try:
        user_id = decode_access_token(creds.credentials, settings)
    except TokenError:
        return None
    user = await session.get(User, user_id)
    if user is None or user.is_bot:
        return None
    return user


async def get_approved_user(
    user: Annotated[User, Depends(get_current_user)],
) -> User:
    """승인된 교인 계정만 통과(pending/rejected는 방문자 권한 → 403)."""
    if user.approval_status != "approved":
        raise HTTPException(status_code=403, detail="가입 승인 후 이용할 수 있어요")
    return user


def require_roles(*codes: str):
    """역할 검사 의존성 팩토리 — 주어진 역할 중 하나라도 가진 **승인** 사용자만 통과.

    사용: `user: User = Depends(require_roles("pastor", "sysadmin"))`
    서버가 최종 판단자(PRD FR-AUTH-06). UI 가드는 편의일 뿐이다.
    시스템 관리자라도 자동 통과시키지 않는다(재정처럼 sysadmin 열람 불가 영역이 있음 — FR-FIN-02).
    """
    unknown = [c for c in codes if c not in ROLE_CODES]
    if unknown or not codes:
        raise ValueError(f"unknown role codes: {unknown or codes}")
    allowed = set(codes)

    async def _dep(
        user: Annotated[User, Depends(get_current_user)],
        session: Annotated[AsyncSession, Depends(get_session)],
    ) -> User:
        roles = await get_user_roles(session, user)
        if not roles & allowed:
            raise HTTPException(status_code=403, detail="권한이 없어요")
        return user

    return _dep


def get_redis(request: Request):
    return request.app.state.redis


SessionDep = Annotated[AsyncSession, Depends(get_session)]
UserDep = Annotated[User, Depends(get_current_user)]
OptionalUserDep = Annotated[User | None, Depends(get_optional_user)]
ApprovedUserDep = Annotated[User, Depends(get_approved_user)]
SettingsDep = Annotated[Settings, Depends(get_settings)]
# 관리자 콘솔 공통(시스템 관리자·담임목사).
AdminDep = Annotated[User, Depends(require_roles("sysadmin", "pastor"))]
