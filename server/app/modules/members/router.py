"""교인 명부·가입 승인 큐 API (FR-AUTH-02·03, FR-ADM-02·03).

GET  /api/v1/members                                — 교인 목록(담임목사·시스템 관리자)
GET  /api/v1/members/me                             — 내 교인 정보·역할
GET  /api/v1/members/roles                          — 역할 코드표
GET  /api/v1/members/signup-queue                   — 승인 대기 계정(담임목사·시스템 관리자)
GET  /api/v1/members/pending                        — 승인 대기 계정 최소 목록(이메일은 sysadmin만 전체)
POST /api/v1/members/signup-queue/{user_id}/approve — 승인(교인 연결/생성 + 역할 부여)
POST /api/v1/members/signup-queue/{user_id}/reject  — 거절
POST /api/v1/members/{user_id}/approve | reject     — 위와 동일(앱 계약용 별칭, pastor/sysadmin 전용)

{user_id}는 **계정(users.id)** 이다. 승인 전에는 교인(members) 행이 아직 없기 때문이다.
"""
from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import select

from app.api.deps import AdminDep, SessionDep, UserDep
from app.models import User
from app.modules.audit.service import client_ip, record_audit
from app.modules.members.models import ROLE_CODES, Member, MemberRole, Role
from app.modules.members.service import approve_user, get_user_roles

router = APIRouter(prefix="/api/v1/members", tags=["members"])


def _member_out(m: Member, roles: list[str] | None = None) -> dict:
    return {
        "id": m.id,
        "name": m.name,
        "status": m.status,
        "is_full_member": m.is_full_member,
        "birth_month": m.birth_month,
        "birth_day": m.birth_day,
        "roles": roles or [],
    }


@router.get("")
async def list_members(session: SessionDep, _admin: AdminDep):
    members = (await session.execute(select(Member).order_by(Member.name))).scalars().all()
    role_rows = (await session.execute(select(MemberRole))).scalars().all()
    by_member: dict[str, list[str]] = {}
    for r in role_rows:
        by_member.setdefault(r.member_id, []).append(r.role_code)
    return {"items": [_member_out(m, sorted(by_member.get(m.id, []))) for m in members]}


@router.get("/me")
async def my_member(session: SessionDep, user: UserDep):
    roles = sorted(await get_user_roles(session, user))
    member = await session.get(Member, user.member_id) if user.member_id else None
    return {
        "approval_status": user.approval_status,
        "roles": roles,
        "member": _member_out(member, roles) if member else None,
    }


@router.get("/roles")
async def list_roles(session: SessionDep, _user: UserDep):
    rows = (await session.execute(select(Role))).scalars().all()
    return {"items": [{"code": r.code, "name_ko": r.name_ko, "kind": r.kind} for r in rows]}


@router.get("/signup-queue")
async def signup_queue(session: SessionDep, _admin: AdminDep):
    rows = (
        await session.execute(
            select(User)
            .where(User.approval_status == "pending", User.is_bot.is_(False))
            .order_by(User.created_at)
        )
    ).scalars().all()
    return {
        "items": [
            {
                "user_id": u.id,
                "nickname": u.nickname,
                "email": u.email,
                "oauth_provider": u.oauth_provider,
                "created_at": u.created_at.isoformat() if u.created_at else None,
            }
            for u in rows
        ]
    }


def _mask_email(email: str | None) -> str | None:
    """이메일 마스킹 — 로컬파트 첫 글자만 남긴다(예: k***@example.com)."""
    if not email or "@" not in email:
        return None if not email else "***"
    local, domain = email.split("@", 1)
    return f"{local[:1]}***@{domain}"


@router.get("/pending")
async def pending_list(session: SessionDep, admin: AdminDep):
    """승인 대기 계정 최소 목록(데이터 최소화).

    필드: id(=user_id, users.id), nickname(교회에서 부르는 이름), email, created_at.
    email은 시스템 관리자에게만 전체, 담임목사에게는 마스킹해 보여준다(본인 확인은 이름으로 충분).
    승인/거절은 `POST /api/v1/members/{id}/approve|reject`.
    """
    is_sysadmin = "sysadmin" in await get_user_roles(session, admin)
    rows = (
        await session.execute(
            select(User)
            .where(User.approval_status == "pending", User.is_bot.is_(False))
            .order_by(User.created_at)
        )
    ).scalars().all()
    return {
        "items": [
            {
                "id": u.id,
                "user_id": u.id,
                "nickname": u.nickname,
                "email": u.email if is_sysadmin else _mask_email(u.email),
                "created_at": u.created_at.isoformat() if u.created_at else None,
            }
            for u in rows
        ]
    }


class ApproveIn(BaseModel):
    # 기존 교인에 연결하려면 member_id, 새 교인을 만들려면 name(없으면 닉네임).
    member_id: str | None = None
    name: str | None = Field(default=None, max_length=50)
    roles: list[str] = Field(default_factory=lambda: ["member"])


async def _pending_user(session, user_id: str) -> User:
    target = await session.get(User, user_id)
    if target is None or target.is_bot:
        raise HTTPException(status_code=404, detail="user not found")
    return target


@router.post("/signup-queue/{user_id}/approve")
async def approve(
    user_id: str, body: ApproveIn, request: Request, session: SessionDep, admin: AdminDep
):
    target = await _pending_user(session, user_id)
    bad = [r for r in body.roles if r not in ROLE_CODES]
    if bad:
        raise HTTPException(status_code=422, detail=f"unknown roles: {bad}")
    # sysadmin 역할 부여는 시스템 관리자만(FR-ADM-03).
    if "sysadmin" in body.roles and "sysadmin" not in await get_user_roles(session, admin):
        raise HTTPException(status_code=403, detail="시스템 관리자 역할은 시스템 관리자만 부여할 수 있어요")
    if body.member_id and await session.get(Member, body.member_id) is None:
        raise HTTPException(status_code=404, detail="member not found")
    member = await approve_user(
        session, target, approver_id=admin.id,
        member_id=body.member_id, name=body.name, roles=body.roles,
    )
    record_audit(
        session, actor_id=admin.id, action="signup.approve", target_type="user",
        target_id=target.id, summary=f"member={member.id} roles={','.join(body.roles)}",
        ip=client_ip(request),
    )
    await session.commit()
    return {"user_id": target.id, "approval_status": target.approval_status, "member_id": member.id}


@router.post("/signup-queue/{user_id}/reject")
async def reject(user_id: str, request: Request, session: SessionDep, admin: AdminDep):
    target = await _pending_user(session, user_id)
    target.approval_status = "rejected"
    record_audit(
        session, actor_id=admin.id, action="signup.reject", target_type="user",
        target_id=target.id, summary="", ip=client_ip(request),
    )
    await session.commit()
    return {"user_id": target.id, "approval_status": target.approval_status}


# 앱 계약용 별칭 — 승인 대기 계정은 아직 members 행이 없으므로 경로의 id는 users.id.
@router.post("/{user_id}/approve")
async def approve_alias(
    user_id: str, body: ApproveIn, request: Request, session: SessionDep, admin: AdminDep
):
    return await approve(user_id, body, request, session, admin)


@router.post("/{user_id}/reject")
async def reject_alias(user_id: str, request: Request, session: SessionDep, admin: AdminDep):
    return await reject(user_id, request, session, admin)
