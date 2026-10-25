"""사용자별 월간 토큰 quota — LLM 호출 전 검사, 호출 후 기록 (LibreChat 패턴)."""
import datetime as dt

from sqlalchemy import update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.models import LlmUsage, UserQuota


def current_period() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y%m")


async def get_or_create_quota(session: AsyncSession, settings: Settings, user_id: str) -> UserQuota:
    period = current_period()
    quota = await session.get(UserQuota, (user_id, period))
    if quota is None:
        quota = UserQuota(
            user_id=user_id,
            period=period,
            token_limit=settings.llm_monthly_token_limit_default,
            tokens_used=0,
        )
        session.add(quota)
        # BL-72: 동시 요청 경합(같은 (user_id, period) 동시 INSERT) → UNIQUE/PK 충돌.
        # IntegrityError면 롤백 후 상대가 넣은 행을 재조회해 반환(둘 다 성공하게).
        try:
            await session.commit()
        except IntegrityError:
            await session.rollback()
            quota = await session.get(UserQuota, (user_id, period))
            if quota is None:
                raise
    return quota


async def quota_exceeded(session: AsyncSession, settings: Settings, user_id: str) -> bool:
    quota = await get_or_create_quota(session, settings, user_id)
    return quota.tokens_used >= quota.token_limit


async def record_usage(
    session: AsyncSession,
    settings: Settings,
    *,
    user_id: str,
    job_id: str | None,
    model: str,
    input_tokens: int,
    output_tokens: int,
    cache_read_tokens: int = 0,
    assistant_key: str | None = None,
) -> None:
    session.add(
        LlmUsage(
            user_id=user_id,
            job_id=job_id,
            model=model,
            assistant_key=assistant_key,
            input_tokens=input_tokens,
            output_tokens=output_tokens,
            cache_read_tokens=cache_read_tokens,
        )
    )
    # 원자 증분: read-modify-write 대신 SQL 원자 UPDATE로 동시 워커/요청 간
    # lost-update(사용량 누락)를 방지한다(sqlite/pg 공통 동작). 먼저 행 존재를 보장.
    quota = await get_or_create_quota(session, settings, user_id)
    delta = input_tokens + output_tokens
    await session.execute(
        update(UserQuota)
        .where(UserQuota.user_id == user_id, UserQuota.period == quota.period)
        .values(tokens_used=UserQuota.tokens_used + delta)
    )
    await session.commit()
