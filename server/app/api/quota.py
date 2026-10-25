from fastapi import APIRouter

from app.agent.quota import get_or_create_quota
from app.api.deps import SessionDep, SettingsDep, UserDep

router = APIRouter(tags=["quota"])


@router.get("/me/quota")
async def my_quota(session: SessionDep, user: UserDep, settings: SettingsDep):
    quota = await get_or_create_quota(session, settings, user.id)
    return {
        "period": quota.period,
        "token_limit": quota.token_limit,
        "tokens_used": quota.tokens_used,
        "remaining": max(0, quota.token_limit - quota.tokens_used),
    }
