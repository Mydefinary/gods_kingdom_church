"""재감사 보안 수정 테스트 (세바스찬 승계, 과금·SSRF 도구·mt_demo 항목은 기능 제거로 삭제).

각 항목의 핵심 보안 계약을 검증한다:
  3. POST /conversations 차단·승인 우회 (403)
  4. 팬아웃 차단 필터 (WS에서 차단 상대 발신 제외)
  5. 비전 첨부 ACL (비멤버 업로더 첨부 미주입)
  7. 쿼터 원자 증분 (lost-update 없음)

conftest의 client/make_user/portal.call 재사용.
"""
import io
import uuid




def _auth(u):
    return u["headers"]


# ─── 3. POST /conversations 차단·승인 우회 ──────────────────────

def _open_dm_flag(client, u, on=True):
    r = client.patch("/api/v1/me", headers=_auth(u), json={"allow_all_dm": on})
    assert r.status_code == 200, r.text


def test_dm_create_requires_approval(client, make_user):
    """상대가 allow_all_dm=False(기본)면 직접 DM 개설 불가 → 403."""
    a, b = make_user(), make_user()
    r = client.post(
        "/api/v1/conversations",
        headers=_auth(a),
        json={"type": "dm", "member_ids": [b["user"]["id"]]},
    )
    assert r.status_code == 403, r.text


def test_dm_create_allowed_when_target_opts_in(client, make_user):
    a, b = make_user(), make_user()
    _open_dm_flag(client, b, True)
    r = client.post(
        "/api/v1/conversations",
        headers=_auth(a),
        json={"type": "dm", "member_ids": [b["user"]["id"]]},
    )
    assert r.status_code == 201, r.text


def test_dm_create_blocked_relationship_403(client, make_user):
    """차단 관계면 상대가 allow_all_dm이어도 403 blocked."""
    a, b = make_user(), make_user()
    _open_dm_flag(client, b, True)
    client.post("/api/v1/blocks", headers=_auth(a), json={"user_id": b["user"]["id"]})
    r = client.post(
        "/api/v1/conversations",
        headers=_auth(a),
        json={"type": "dm", "member_ids": [b["user"]["id"]]},
    )
    assert r.status_code == 403, r.text


def test_group_create_blocked_member_403(client, make_user):
    """생성자와 차단관계인 멤버가 있으면 그룹 생성 403."""
    a, b = make_user(), make_user()
    client.post("/api/v1/blocks", headers=_auth(a), json={"user_id": b["user"]["id"]})
    r = client.post(
        "/api/v1/conversations",
        headers=_auth(a),
        json={"type": "group", "member_ids": [b["user"]["id"]], "title": "g"},
    )
    assert r.status_code == 403, r.text


# ─── 4. 팬아웃 차단 필터 (WS) ────────────────────────────────────

def _recv_type(ws, wanted, tries=10):
    for _ in range(tries):
        evt = ws.receive_json()
        if evt["type"] == wanted:
            return evt
    raise AssertionError(f"event {wanted} not received")


def test_fanout_excludes_blocked_recipient(client, make_user):
    """a가 b를 차단하면 b가 그룹에 보낸 메시지는 a의 WS로 전달되지 않는다.

    무한 대기를 피하려고: b가 먼저 보낸 뒤 a가 자기 메시지를 보낸다. a의 WS가
    처음 받는 message.new는 (차단으로 b것이 제외되어) a 자신의 메시지여야 한다.
    """
    a, b = make_user("팬아웃A"), make_user("팬아웃B")
    r = client.post(
        "/api/v1/conversations",
        headers=_auth(a),
        json={"type": "group", "member_ids": [b["user"]["id"]], "title": "fg"},
    )
    conv = r.json()["id"]
    client.post("/api/v1/blocks", headers=_auth(a), json={"user_id": b["user"]["id"]})

    with client.websocket_connect(f"/ws?token={a['access_token']}") as ws_a:
        # b 발신(차단 → a에게 미전달)
        client.post(
            f"/api/v1/conversations/{conv}/messages",
            headers=_auth(b),
            json={"client_msg_id": str(uuid.uuid4()),
                  "content": {"type": "text", "text": "차단상대 메시지"}},
        )
        # a 발신(자기 자신은 전달됨)
        r = client.post(
            f"/api/v1/conversations/{conv}/messages",
            headers=_auth(a),
            json={"client_msg_id": str(uuid.uuid4()),
                  "content": {"type": "text", "text": "내 메시지"}},
        )
        my_id = r.json()["message_id"]
        evt = _recv_type(ws_a, "message.new")
        # 처음 받은 message.new가 내 메시지 → b의 메시지는 팬아웃에서 제외됨
        assert evt["payload"]["message_id"] == my_id
        assert evt["payload"]["content"]["text"] == "내 메시지"


# ─── 5. 비전 첨부 ACL ────────────────────────────────────────────

def _png_bytes():
    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (12, 12), "red").save(buf, format="PNG")
    return buf.getvalue()


def test_vision_attachment_acl(client, make_user, monkeypatch):
    """비멤버·비본인 업로더의 첨부는 미주입(None), 본인 업로더는 주입."""
    from app.agent import loop as loop_mod

    u = make_user()
    stranger = make_user()
    png = _png_bytes()

    class _FakeStorage:
        def read(self, path):
            return png

    monkeypatch.setattr(loop_mod, "get_storage", lambda settings: _FakeStorage())
    conv_id = u["bot_conversation_id"]  # u는 멤버, stranger는 비멤버

    async def _go():
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import Attachment, new_ulid

        s = get_settings()
        async with SessionLocal() as session:
            foreign = Attachment(
                id=new_ulid(), uploader_id=stranger["user"]["id"], kind="image",
                mime="image/png", size=len(png), storage_path="f/x.png",
            )
            own = Attachment(
                id=new_ulid(), uploader_id=u["user"]["id"], kind="image",
                mime="image/png", size=len(png), storage_path="f/y.png",
            )
            session.add_all([foreign, own])
            await session.commit()
            denied = await loop_mod._load_image_block(
                session, s, foreign.id,
                user_id=u["user"]["id"], conversation_id=conv_id,
            )
            allowed = await loop_mod._load_image_block(
                session, s, own.id,
                user_id=u["user"]["id"], conversation_id=conv_id,
            )
            return denied, allowed

    denied, allowed = client.portal.call(_go)
    assert denied is None
    assert allowed is not None


# ─── 7. 쿼터 원자 증분 ──────────────────────────────────────────

def test_quota_atomic_increment_no_lost_update(client, make_user):
    """두 세션이 각각 사용량 기록 → 원자 UPDATE라 합산(lost-update 없음)."""
    u = make_user()
    uid = u["user"]["id"]

    async def _go():
        from app.agent.quota import get_or_create_quota, record_usage
        from app.config import get_settings
        from app.db import SessionLocal

        s = get_settings()
        async with SessionLocal() as s1, SessionLocal() as s2:
            # 두 세션 모두 현재 0을 읽는다(stale ORM). 원자 UPDATE면 합산되어야 한다.
            await get_or_create_quota(s1, s, uid)
            await get_or_create_quota(s2, s, uid)
            await record_usage(
                s1, s, user_id=uid, job_id=None, model="m",
                input_tokens=100, output_tokens=0,
            )
            await record_usage(
                s2, s, user_id=uid, job_id=None, model="m",
                input_tokens=50, output_tokens=0,
            )
        async with SessionLocal() as s3:
            q = await get_or_create_quota(s3, s, uid)
            return q.tokens_used

    total = client.portal.call(_go)
    assert total == 150
