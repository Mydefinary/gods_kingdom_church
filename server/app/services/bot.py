"""LLM 봇 계정 코어 — 교회 도우미 봇 1개만 둔다(세바스찬의 다중 비서·템플릿 카탈로그 제거)."""
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.models import User

MAIN_BOT_KEY = "main"


async def get_bot_user(session: AsyncSession, settings: Settings) -> User:
    """도우미 봇(assistant_key=='main') 반환. 없으면 is_bot 첫 봇 (폴백)."""
    bot = (
        await session.execute(select(User).where(User.assistant_key == MAIN_BOT_KEY))
    ).scalars().first()
    if bot is None:
        bot = (
            await session.execute(select(User).where(User.is_bot.is_(True)))
        ).scalars().first()
    if bot is None:
        raise RuntimeError("bot user not seeded")
    return bot


async def get_assistant_bot(session: AsyncSession, key: str) -> User | None:
    """assistant_key==key 인 봇 반환 (없으면 None)."""
    return (
        await session.execute(select(User).where(User.assistant_key == key))
    ).scalars().first()


async def ensure_bot_user(session: AsyncSession, settings: Settings) -> User:
    """도우미 봇 계정 시딩(멱등). 봇은 가입 승인 대상이 아니므로 approved로 둔다."""
    bot = (
        await session.execute(select(User).where(User.email == settings.bot_email))
    ).scalars().first()
    if bot is None:
        bot = User(
            email=settings.bot_email,
            password_hash=None,
            nickname=settings.bot_nickname,
            is_bot=True,
            assistant_key=MAIN_BOT_KEY,
            approval_status="approved",
        )
        session.add(bot)
        await session.commit()
    elif bot.assistant_key != MAIN_BOT_KEY:
        bot.assistant_key = MAIN_BOT_KEY
        await session.commit()
    return bot
