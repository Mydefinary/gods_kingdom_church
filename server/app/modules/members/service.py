"""교인·역할 서비스 — 역할 조회, 역할 시드, 최초 관리자 부트스트랩, 가입 승인."""
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.models import User
from app.modules.members.models import (
    AUX_ROLES,
    ROLE_CODES,
    ROLE_NAMES_KO,
    Member,
    MemberRole,
    Role,
)


async def ensure_roles(session: AsyncSession) -> None:
    """roles 코드표 멱등 시드(기동 시 1회)."""
    existing = set((await session.execute(select(Role.code))).scalars().all())
    for code in ROLE_CODES:
        if code not in existing:
            session.add(
                Role(code=code, name_ko=ROLE_NAMES_KO[code],
                     kind="aux" if code in AUX_ROLES else "base")
            )
    await session.commit()


async def get_user_roles(session: AsyncSession, user: User) -> set[str]:
    """사용자의 유효 역할 집합. 미승인·교인 미연결이면 {'visitor'}."""
    if user.approval_status != "approved" or not user.member_id:
        return {"visitor"}
    rows = (
        await session.execute(
            select(MemberRole.role_code).where(MemberRole.member_id == user.member_id)
        )
    ).scalars().all()
    return set(rows) or {"visitor"}


async def grant_roles(
    session: AsyncSession, member_id: str, codes: list[str], *, granted_by: str | None
) -> None:
    """역할 부여(이미 있으면 건너뜀). commit은 호출자 책임."""
    current = set(
        (
            await session.execute(
                select(MemberRole.role_code).where(MemberRole.member_id == member_id)
            )
        ).scalars().all()
    )
    for code in codes:
        if code in ROLE_CODES and code not in current:
            session.add(
                MemberRole(member_id=member_id, role_code=code, granted_by_user_id=granted_by)
            )


async def approve_user(
    session: AsyncSession,
    user: User,
    *,
    approver_id: str | None,
    member_id: str | None = None,
    name: str | None = None,
    roles: list[str] | None = None,
) -> Member:
    """가입 승인: 기존 교인에 연결하거나 새 교인을 만들고 역할을 부여. commit은 호출자 책임."""
    member = await session.get(Member, member_id) if member_id else None
    if member is None:
        member = Member(name=(name or user.nickname)[:50])
        session.add(member)
        await session.flush()
    user.member_id = member.id
    user.approval_status = "approved"
    await grant_roles(session, member.id, roles or ["member"], granted_by=approver_id)
    return member


async def maybe_bootstrap_sysadmin(session: AsyncSession, settings: Settings, user: User) -> bool:
    """BOOTSTRAP_SYSADMIN_EMAILS에 있는 이메일이면 자동 승인 + member·sysadmin 역할."""
    if not user.email or user.email.lower() not in settings.bootstrap_sysadmin_email_list():
        return False
    if user.approval_status == "approved" and user.member_id:
        return False
    await approve_user(session, user, approver_id=None, roles=["member", "sysadmin"])
    return True
