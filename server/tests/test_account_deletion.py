"""회원 탈퇴(DELETE /api/v1/me) 테스트 — 데이터 삭제권(FR-AUTH-07).

검증:
  ① 미인증 401
  ② 사용자 생성 + 여러 데이터(기도·알림·대화·메시지·교회 기록) 후 DELETE /me → 204,
     그 사용자 데이터 삭제 + User 삭제, 교회 기록은 작성자만 NULL로 분리되어 보존, 교인 명부 보존
  ③ 그룹/공유 대화 보존 — 다른 멤버의 데이터/대화가 사라지지 않음
  ④ FK 위반 없이 완료
  ⑤ 삭제 후 그 토큰으로 접근 401
"""
import asyncio
import datetime as dt
import uuid

from sqlalchemy import func, select

from app.db import SessionLocal
from app.models import (
    AuditLog,
    Bulletin,
    Conversation,
    ConversationMember,
    Device,
    Member,
    Message,
    PrayerIntercession,
    PrayerReminder,
    PrayerRequest,
    User,
)


def _run(coro):
    # asyncio.run(): 다른 async 테스트가 루프를 닫은 뒤에도 안전(테스트 순서 오염 방지).
    return asyncio.run(coro)


async def _count(model, *where):
    async with SessionLocal() as session:
        stmt = select(func.count()).select_from(model)
        for w in where:
            stmt = stmt.where(w)
        return int((await session.execute(stmt)).scalar_one())


async def _seed_extra(uid: str, member_id: str) -> str:
    """API가 아직 없는 user-scoped 레코드를 직접 적재 — 삭제 커버리지 확대. bulletin id 반환."""
    async with SessionLocal() as session:
        pr = PrayerRequest(member_id=member_id, author_user_id=uid, title="가족 건강")
        session.add(pr)
        await session.flush()
        session.add(PrayerIntercession(prayer_request_id=pr.id, user_id=uid))
        session.add(PrayerReminder(user_id=uid, prayer_request_id=pr.id,
                                   weekdays=[0, 2], remind_time="21:00"))
        b = Bulletin(service_date=dt.date(2000, 1, 2) + dt.timedelta(days=int(uuid.uuid4().int % 30000)),
                     year=2027, week=1, created_by_user_id=uid)
        session.add(b)
        session.add(AuditLog(actor_user_id=uid, action="test.seed", target_type="user", target_id=uid))
        await session.commit()
        return b.id


def test_delete_me_unauthenticated_401(client):
    r = client.delete("/api/v1/me")
    assert r.status_code == 401


def test_delete_me_removes_all_own_data(client, make_user):
    u = make_user("탈퇴자")
    uid = u["user"]["id"]
    member_id = u["member_id"]
    h = u["headers"]

    # 봇 DM 에 메시지 전송 (본인 메시지 + bot_dm 대화)
    bot_conv = u["bot_conversation_id"]
    r = client.post(
        f"/api/v1/conversations/{bot_conv}/messages",
        headers=h,
        json={"client_msg_id": "m1", "content": {"type": "text", "text": "안녕"}},
    )
    assert r.status_code == 201, r.text

    bulletin_id = _run(_seed_extra(uid, member_id))

    # 사전 조건
    assert _run(_count(PrayerRequest, PrayerRequest.author_user_id == uid)) == 1
    assert _run(_count(Message, Message.sender_id == uid)) >= 1

    # ── 탈퇴 ──
    r = client.delete("/api/v1/me", headers=h)
    assert r.status_code == 204, r.text

    # ── 본인 데이터 삭제 + User 삭제 ──
    assert _run(_count(User, User.id == uid)) == 0
    assert _run(_count(PrayerRequest, PrayerRequest.author_user_id == uid)) == 0
    assert _run(_count(PrayerReminder, PrayerReminder.user_id == uid)) == 0
    assert _run(_count(PrayerIntercession, PrayerIntercession.user_id == uid)) == 0
    assert _run(_count(Device, Device.user_id == uid)) == 0
    assert _run(_count(Message, Message.sender_id == uid)) == 0
    assert _run(_count(ConversationMember, ConversationMember.user_id == uid)) == 0
    assert _run(_count(Conversation, Conversation.id == bot_conv)) == 0
    # 교회 기록은 보존(작성자만 분리), 교인 명부도 보존
    assert _run(_count(Bulletin, Bulletin.id == bulletin_id, Bulletin.created_by_user_id.is_(None))) == 1
    assert _run(_count(AuditLog, AuditLog.actor_user_id == uid)) == 0
    assert _run(_count(Member, Member.id == member_id)) == 1


def test_delete_me_invalidates_token(client, make_user):
    u = make_user("토큰무효화")
    h = u["headers"]
    # 탈퇴 전엔 /me 200
    assert client.get("/api/v1/me", headers=h).status_code == 200
    # 탈퇴
    assert client.delete("/api/v1/me", headers=h).status_code == 204
    # 같은 토큰으로 재접근 → 401 (user 없음)
    assert client.get("/api/v1/me", headers=h).status_code == 401
    assert client.delete("/api/v1/me", headers=h).status_code == 401


def test_delete_me_preserves_shared_group(client, make_user):
    """그룹 대화는 보존: 탈퇴자가 나가도 대화·다른 멤버·다른 멤버 메시지는 그대로."""
    a = make_user("그룹탈퇴자")
    b = make_user("그룹잔류자")

    # a 가 b 와 그룹 생성
    r = client.post(
        "/api/v1/conversations",
        headers=a["headers"],
        json={"type": "group", "member_ids": [b["user"]["id"]], "title": "공유방"},
    )
    assert r.status_code == 201, r.text
    conv_id = r.json()["id"]

    # 양쪽 모두 메시지 전송
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=a["headers"],
        json={"client_msg_id": "a1", "content": {"type": "text", "text": "a의 메시지"}},
    )
    assert r.status_code == 201, r.text
    r = client.post(
        f"/api/v1/conversations/{conv_id}/messages",
        headers=b["headers"],
        json={"client_msg_id": "b1", "content": {"type": "text", "text": "b의 메시지"}},
    )
    assert r.status_code == 201, r.text

    a_uid = a["user"]["id"]
    b_uid = b["user"]["id"]

    # a 탈퇴
    r = client.delete("/api/v1/me", headers=a["headers"])
    assert r.status_code == 204, r.text

    # 대화 자체는 보존
    assert _run(_count(Conversation, Conversation.id == conv_id)) == 1
    # b 의 멤버십 보존, a 의 멤버십 제거
    assert _run(
        _count(
            ConversationMember,
            ConversationMember.conversation_id == conv_id,
            ConversationMember.user_id == b_uid,
        )
    ) == 1
    assert _run(_count(ConversationMember, ConversationMember.user_id == a_uid)) == 0
    # b 사용자/데이터 보존
    assert _run(_count(User, User.id == b_uid)) == 1
    # b 의 메시지 보존, a 의 메시지 삭제
    assert _run(
        _count(
            Message,
            Message.conversation_id == conv_id,
            Message.sender_id == b_uid,
        )
    ) == 1
    assert _run(_count(Message, Message.sender_id == a_uid)) == 0

    # b 는 여전히 정상 접근 가능 + 대화 조회 가능
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=b["headers"])
    assert r.status_code == 200, r.text


def test_delete_me_no_orphans_with_church_records(client, make_user):
    """FK 안전: 기도·알림·교회 기록이 얽힌 사용자 삭제가 예외 없이 완료된다."""
    u = make_user("FK안전")
    uid = u["user"]["id"]
    _run(_seed_extra(uid, u["member_id"]))
    r = client.delete("/api/v1/me", headers=u["headers"])
    assert r.status_code == 204, r.text
    assert _run(_count(PrayerRequest, PrayerRequest.author_user_id == uid)) == 0
