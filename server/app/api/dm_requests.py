"""대화 승인제(대화 요청) API.

흐름:
  - 상대의 allow_all_dm == True  → 곧장 DM 개설.
  - 상대가 OFF(기본)            → 대화 요청 생성. 상대가 승인해야 DM 개설.

세바스찬의 개인 QR 명함 기능은 전화번호 등 명함 필드를 저장하므로 데이터 최소화 원칙에 따라 제거했다.
"""

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import and_, or_, select

from app.api.deps import SessionDep, SettingsDep, UserDep, get_redis
from app.models import (
    Conversation,
    ConversationMember,
    ConversationRequest,
    Message,
    User,
    utcnow,
)

dm_requests_router = APIRouter(prefix="/dm-requests", tags=["dm-requests"])


# ---------- 공용: DM get-or-create ----------

async def get_or_create_dm(session, a_id: str, b_id: str) -> str:
    """두 사용자 간 1:1 dm을 get-or-create하고 conversation_id를 반환.

    contacts.get_or_create_dm 엔드포인트와 동일한 규칙. 호출자가 commit 책임.
    """
    from sqlalchemy import func

    my_dm_ids = (
        select(ConversationMember.conversation_id)
        .join(Conversation, Conversation.id == ConversationMember.conversation_id)
        .where(ConversationMember.user_id == a_id, Conversation.type == "dm")
    ).scalar_subquery()
    shared = (
        await session.execute(
            select(ConversationMember.conversation_id).where(
                ConversationMember.user_id == b_id,
                ConversationMember.conversation_id.in_(my_dm_ids),
            )
        )
    ).scalars().all()
    for conv_id in shared:
        count = (
            await session.execute(
                select(func.count())
                .select_from(ConversationMember)
                .where(ConversationMember.conversation_id == conv_id)
            )
        ).scalar_one()
        if count == 2:
            return conv_id

    conv = Conversation(type="dm")
    session.add(conv)
    await session.flush()
    session.add_all(
        [
            ConversationMember(conversation_id=conv.id, user_id=a_id, role="owner"),
            ConversationMember(conversation_id=conv.id, user_id=b_id, role="member"),
        ]
    )
    return conv.id


def _request_out(req: ConversationRequest, other: User | None) -> dict:
    return {
        "id": req.id,
        "requester_id": req.requester_id,
        "target_id": req.target_id,
        "status": req.status,
        "message": req.message,
        "intro": req.intro,
        "conversation_id": req.conversation_id,
        "created_at": req.created_at.isoformat() if req.created_at else None,
        "decided_at": req.decided_at.isoformat() if req.decided_at else None,
        "other": (
            {
                "id": other.id,
                "nickname": other.nickname,
                "email": other.email,
                "avatar_url": f"/users/{other.id}/photo" if other.avatar_path else None,
            }
            if other is not None
            else None
        ),
    }


# ---------- 대화 요청 ----------

class DmRequestIn(BaseModel):
    target_id: str
    message: str | None = Field(default=None, max_length=500)
    # IMP-32: 짧은 자기소개(≤20자). 서버에서 20자 truncate(초과해도 거부하지 않고 잘라 저장).
    intro: str | None = Field(default=None, max_length=200)


def _norm_intro(v: str | None) -> str | None:
    """자기소개 정규화: 좌우 공백 제거 후 20자 truncate. 빈 값은 None."""
    if v is None:
        return None
    v = v.strip()[:20]
    return v or None


@dm_requests_router.post("", status_code=201)
async def create_dm_request(
    body: DmRequestIn,
    session: SessionDep,
    user: UserDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    """대화 요청 보내기.

    - 상대가 allow_all_dm이면 곧장 DM을 만들고 status='accepted'로 즉시 연결.
    - 이미 dm이 있으면 그 conversation을 반환.
    - 중복 pending이면 기존 요청을 반환(409 대신 멱등 친화).
    """
    if body.target_id == user.id:
        raise HTTPException(status_code=422, detail="cannot request yourself")
    target = await session.get(User, body.target_id)
    if target is None or target.is_bot:
        raise HTTPException(status_code=404, detail="user not found")

    # BL-26: 차단 관계가 있으면 요청을 만들지 않고 조용히 무시(숨김).
    # 차단당한 사실/대상 존재를 노출하지 않도록 거부가 아닌 'rejected' 가짜 결과를 반환.
    from app.api.blocks import is_blocked_between

    if await is_blocked_between(session, user.id, target.id):
        return {"status": "rejected"}

    # 이미 둘 사이에 dm이 있으면 요청 불필요 — 바로 그 대화로.
    existing_conv = await get_or_create_dm_if_exists(session, user.id, target.id)
    if existing_conv is not None:
        return {"status": "connected", "conversation_id": existing_conv}

    intro = _norm_intro(body.intro)

    # 상대가 모두 허용 → 즉시 개설.
    if target.allow_all_dm:
        conv_id = await get_or_create_dm(session, user.id, target.id)
        req = ConversationRequest(
            requester_id=user.id,
            target_id=target.id,
            status="accepted",
            message=body.message,
            intro=intro,
            conversation_id=conv_id,
            decided_at=utcnow(),
        )
        session.add(req)
        await session.commit()
        return {"status": "connected", "conversation_id": conv_id}

    # 기존 pending 요청이 있으면 멱등 반환.
    pending = (
        await session.execute(
            select(ConversationRequest).where(
                ConversationRequest.requester_id == user.id,
                ConversationRequest.target_id == target.id,
                ConversationRequest.status == "pending",
            )
        )
    ).scalars().first()
    if pending is not None:
        return {"status": "pending", "request_id": pending.id}

    # IMP-33: 스팸 가드 — 여기서부터는 '신규 pending 요청 생성' 경로다.
    # 즉시연결/기존대화/차단/중복pending은 위에서 이미 반환했으므로 정상 흐름은
    # 카운트되지 않는다. 레이트리밋·팬아웃 버스트 초과 시 요청을 만들지 않고
    # 부드럽게 거절(차단 사실/임계 비노출, soft-reject).
    from app.services.dm_spam_guard import is_spam_request, record_request

    decision = await is_spam_request(
        redis, settings, user.id, target.id, intro=intro
    )
    if not decision.allowed:
        # 429로 명확히 알리되, 정상 사용자 재시도를 유도하는 부드러운 안내.
        raise HTTPException(
            status_code=429,
            detail="대화 요청을 잠시 후 다시 보내주세요.",
        )

    req = ConversationRequest(
        requester_id=user.id,
        target_id=target.id,
        status="pending",
        message=body.message,
        intro=intro,
    )
    session.add(req)
    await session.commit()
    # 판정 통과 후 실제 생성 시에만 이력 기록(생성 안 한 멱등/즉시연결은 미기록).
    await record_request(redis, settings, user.id, target.id)
    return {"status": "pending", "request_id": req.id}


async def get_or_create_dm_if_exists(session, a_id: str, b_id: str) -> str | None:
    """이미 존재하는 dm conversation_id만 반환(없으면 None, 생성하지 않음)."""
    from sqlalchemy import func

    my_dm_ids = (
        select(ConversationMember.conversation_id)
        .join(Conversation, Conversation.id == ConversationMember.conversation_id)
        .where(ConversationMember.user_id == a_id, Conversation.type == "dm")
    ).scalar_subquery()
    shared = (
        await session.execute(
            select(ConversationMember.conversation_id).where(
                ConversationMember.user_id == b_id,
                ConversationMember.conversation_id.in_(my_dm_ids),
            )
        )
    ).scalars().all()
    for conv_id in shared:
        count = (
            await session.execute(
                select(func.count())
                .select_from(ConversationMember)
                .where(ConversationMember.conversation_id == conv_id)
            )
        ).scalar_one()
        if count == 2:
            return conv_id
    return None


@dm_requests_router.get("/incoming")
async def list_incoming(session: SessionDep, user: UserDep, status: str = "pending"):
    """받은 요청 목록. status=pending|accepted|rejected|all."""
    stmt = select(ConversationRequest).where(ConversationRequest.target_id == user.id)
    if status != "all":
        stmt = stmt.where(ConversationRequest.status == status)
    stmt = stmt.order_by(ConversationRequest.created_at.desc())
    rows = (await session.execute(stmt)).scalars().all()
    out = []
    for req in rows:
        other = await session.get(User, req.requester_id)
        out.append(_request_out(req, other))
    return {"requests": out}


@dm_requests_router.get("/outgoing")
async def list_outgoing(session: SessionDep, user: UserDep, status: str = "all"):
    """보낸 요청 목록."""
    stmt = select(ConversationRequest).where(ConversationRequest.requester_id == user.id)
    if status != "all":
        stmt = stmt.where(ConversationRequest.status == status)
    stmt = stmt.order_by(ConversationRequest.created_at.desc())
    rows = (await session.execute(stmt)).scalars().all()
    out = []
    for req in rows:
        other = await session.get(User, req.target_id)
        out.append(_request_out(req, other))
    return {"requests": out}


@dm_requests_router.get("/incoming/count")
async def incoming_count(session: SessionDep, user: UserDep):
    """미처리(pending) 받은 요청 수 — 배지/알림용."""
    from sqlalchemy import func

    n = (
        await session.execute(
            select(func.count())
            .select_from(ConversationRequest)
            .where(
                ConversationRequest.target_id == user.id,
                ConversationRequest.status == "pending",
            )
        )
    ).scalar_one()
    return {"count": n}


@dm_requests_router.post("/{request_id}/accept")
async def accept_request(request_id: str, session: SessionDep, user: UserDep):
    """받은 요청 승인 → DM 개설. 본인(target)만 가능."""
    req = await session.get(ConversationRequest, request_id)
    if req is None or req.target_id != user.id:
        raise HTTPException(status_code=404, detail="request not found")
    if req.status != "pending":
        # 이미 처리됨 — 멱등하게 결과 반환.
        return {"status": req.status, "conversation_id": req.conversation_id}

    conv_id = await get_or_create_dm(session, req.requester_id, req.target_id)
    req.status = "accepted"
    req.conversation_id = conv_id
    req.decided_at = utcnow()

    # 요청 메시지가 있으면 요청자 발신 첫 메시지로 넣어준다(있으면 자연스러운 첫 인사).
    if req.message:
        session.add(
            Message(
                conversation_id=conv_id,
                sender_id=req.requester_id,
                content={"type": "text", "text": req.message},
            )
        )
    await session.commit()
    return {"status": "accepted", "conversation_id": conv_id}


@dm_requests_router.post("/{request_id}/reject", status_code=200)
async def reject_request(request_id: str, session: SessionDep, user: UserDep):
    """받은 요청 거절. 본인(target)만 가능."""
    req = await session.get(ConversationRequest, request_id)
    if req is None or req.target_id != user.id:
        raise HTTPException(status_code=404, detail="request not found")
    if req.status == "pending":
        req.status = "rejected"
        req.decided_at = utcnow()
        await session.commit()
    return {"status": req.status}


@dm_requests_router.delete("/{request_id}", status_code=204)
async def withdraw_request(request_id: str, session: SessionDep, user: UserDep):
    """보낸 요청 철회. 요청자(requester)만, pending일 때만."""
    req = await session.get(ConversationRequest, request_id)
    if req is None or req.requester_id != user.id:
        raise HTTPException(status_code=404, detail="request not found")
    if req.status != "pending":
        raise HTTPException(status_code=409, detail="already decided")
    await session.delete(req)
    await session.commit()
    return None

