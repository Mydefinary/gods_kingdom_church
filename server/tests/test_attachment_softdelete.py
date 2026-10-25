"""IMP-05 첨부 소프트삭제·숨김 테스트.

① hide_oldest_until_under_quota — 오래된 것부터 hidden_at 설정
② hidden_at 첨부는 visible 사용량 집계(used_bytes_visible)에서 제외
③ 숨김 첨부 다운로드 → 410 Gone
④ 정상(hidden_at=None) 첨부 다운로드는 계속 200
⑤ 쿼터 미초과 시 cleanup 함수 호출해도 아무것도 숨기지 않음
"""
import datetime as dt
import io

import pytest


# ── DB 헬퍼 ──────────────────────────────────────────────────────────


async def _set_plan(user_id: str, plan: str) -> None:
    from app.db import SessionLocal
    from app.models import User as UserModel
    async with SessionLocal() as session:
        user = await session.get(UserModel, user_id)
        user.plan = plan
        await session.commit()


async def _seed_attachment(
    user_id: str,
    size_bytes: int,
    storage_path: str = "seed/dummy.png",
    hidden: bool = False,
) -> str:
    """더미 Attachment 행 삽입 후 id 반환."""
    from app.db import SessionLocal
    from app.models import Attachment
    async with SessionLocal() as session:
        att = Attachment(
            uploader_id=user_id, kind="image", storage_path=storage_path,
            mime="image/png", size=size_bytes, size_bytes=size_bytes,
            hidden_at=dt.datetime.now(dt.timezone.utc) if hidden else None,
        )
        session.add(att)
        await session.commit()
        return att.id


async def _get_hidden_at(attachment_id: str):
    from app.db import SessionLocal
    from app.models import Attachment
    async with SessionLocal() as session:
        att = await session.get(Attachment, attachment_id)
        return att.hidden_at if att else None


async def _run_cleanup(user_id: str, quota_bytes: int) -> list[str]:
    from app.db import SessionLocal
    from app.services.attachment_cleanup import hide_oldest_until_under_quota
    async with SessionLocal() as session:
        hidden = await hide_oldest_until_under_quota(session, user_id, quota_bytes)
        await session.commit()
        return hidden


async def _used_bytes(user_id: str) -> int:
    from app.db import SessionLocal
    from app.services.attachment_cleanup import used_bytes_visible
    async with SessionLocal() as session:
        return await used_bytes_visible(session, user_id)


def _png_file():
    return {"file": ("a.png", io.BytesIO(b"\x89PNG\r\n\x1a\n" + b"0" * 64), "image/png")}


# ── ① 오래된 것부터 hidden_at 설정 ──────────────────────────────────

def test_hide_oldest_first(client, make_user):
    """쿼터 초과 시 가장 오래된 첨부부터 숨김 처리된다."""
    u = make_user()
    uid = u["user"]["id"]

    # 각각 500B 첨부 2개 삽입 (총 1000B)
    id1 = client.portal.call(_seed_attachment, uid, 500, "seed/old.png")
    id2 = client.portal.call(_seed_attachment, uid, 500, "seed/new.png")

    # 쿼터 600B → 1000B > 600B이므로 오래된 id1부터 숨겨야 한다
    hidden = client.portal.call(_run_cleanup, uid, 600)

    assert id1 in hidden
    assert id2 not in hidden
    assert client.portal.call(_get_hidden_at, id1) is not None
    assert client.portal.call(_get_hidden_at, id2) is None


# ── ② 숨김 첨부는 visible 집계에서 제외 ─────────────────────────────

def test_hidden_excluded_from_usage(client, make_user):
    """hidden_at이 설정된 첨부는 used_bytes_visible에서 제외된다."""
    u = make_user()
    uid = u["user"]["id"]

    client.portal.call(_seed_attachment, uid, 300, "seed/vis.png", False)
    client.portal.call(_seed_attachment, uid, 200, "seed/hid.png", True)

    used = client.portal.call(_used_bytes, uid)
    assert used == 300  # 숨긴 200B 제외


# ── ③ 숨김 첨부 다운로드 → 410 ──────────────────────────────────────

def test_hidden_attachment_download_410(client, make_user):
    """숨긴 첨부를 다운로드하면 410 Gone."""
    u = make_user()
    uid = u["user"]["id"]
    client.portal.call(_set_plan, uid, "family")

    # 업로드 후 직접 숨기기
    r = client.post("/api/v1/attachments", headers=u["headers"], files=_png_file())
    assert r.status_code == 201, r.text
    att_id = r.json()["attachment_id"]

    # DB에서 직접 hidden_at 설정
    async def _hide(aid: str):
        from app.db import SessionLocal
        from app.models import Attachment
        async with SessionLocal() as session:
            att = await session.get(Attachment, aid)
            att.hidden_at = dt.datetime.now(dt.timezone.utc)
            await session.commit()

    client.portal.call(_hide, att_id)

    r = client.get(f"/api/v1/attachments/{att_id}", headers=u["headers"])
    assert r.status_code == 410, r.text
    assert "숨겨졌어요" in r.json()["detail"]


# ── ④ 정상 첨부 다운로드는 계속 200 ─────────────────────────────────

def test_visible_attachment_download_ok(client, make_user):
    """hidden_at=None인 정상 첨부는 200으로 다운로드된다."""
    u = make_user()
    uid = u["user"]["id"]
    client.portal.call(_set_plan, uid, "family")

    r = client.post("/api/v1/attachments", headers=u["headers"], files=_png_file())
    assert r.status_code == 201, r.text
    att_id = r.json()["attachment_id"]

    r = client.get(f"/api/v1/attachments/{att_id}", headers=u["headers"])
    assert r.status_code == 200, r.text


# ── ⑤ 쿼터 미초과 시 cleanup 호출해도 아무것도 안 숨김 ──────────────

def test_no_hide_when_under_quota(client, make_user):
    """사용량이 쿼터 아래이면 cleanup을 호출해도 숨겨지는 첨부가 없다."""
    u = make_user()
    uid = u["user"]["id"]

    client.portal.call(_seed_attachment, uid, 100)

    # 쿼터 1000B → 사용 100B → 초과 없음
    hidden = client.portal.call(_run_cleanup, uid, 1000)
    assert hidden == []
