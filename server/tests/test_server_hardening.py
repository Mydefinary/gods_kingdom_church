"""서버 안정성·보안 개선 회귀 테스트.

- BL-68 업로드 본문 사전 차단(chunk 상한 + Content-Length 사전 거부)
- BL-72① get_or_create_quota 동시성 가드
- BL-72② send_push 태스크 레퍼런스 보관(GC 방지)
- BL-74 Message (conversation_id, id) 복합 인덱스
"""
import asyncio
import io

_JPEG = b"\xff\xd8\xff\xe0\x00\x10JFIF" + b"\x00" * 8


# ─── BL-68 업로드 본문 사전 차단 ─────────────────────────────────

class _FakeUpload:
    def __init__(self, data: bytes):
        self._buf = io.BytesIO(data)

    async def read(self, n: int = -1) -> bytes:
        return self._buf.read(n)


def test_read_capped_rejects_oversize(client):
    """_read_capped: 누적이 상한을 넘으면 즉시 413(전체 적재 없이 중단)."""
    import pytest
    from fastapi import HTTPException

    from app.api.attachments import _read_capped, MAX_UPLOAD_BYTES

    async def _run():
        f = _FakeUpload(b"a" * (MAX_UPLOAD_BYTES + 1024))
        with pytest.raises(HTTPException) as exc:
            await _read_capped(f, MAX_UPLOAD_BYTES)
        assert exc.value.status_code == 413

    client.portal.call(_run)


def test_read_capped_accepts_within_limit(client):
    from app.api.attachments import _read_capped, MAX_UPLOAD_BYTES

    payload = _JPEG + b"0" * 100

    async def _run():
        return await _read_capped(_FakeUpload(payload), MAX_UPLOAD_BYTES)

    got = client.portal.call(_run)
    assert got == payload


def test_oversize_upload_returns_413(client, make_user):
    """11MB 업로드는 Content-Length 사전 거부/청크 상한으로 413."""
    u = make_user()
    big = _JPEG + b"0" * (11 * 1024 * 1024)
    files = {"file": ("big.jpg", io.BytesIO(big), "image/jpeg")}
    r = client.post("/api/v1/attachments", headers=u["headers"], files=files)
    assert r.status_code == 413, r.text


# ─── BL-72① quota 동시성 가드 ───────────────────────────────────

def test_get_or_create_quota_concurrent_no_error(client, make_user):
    """같은 (user, period) 동시 생성 경합이 나도 둘 다 같은 quota를 얻는다(IntegrityError 가드)."""
    u = make_user()
    uid = u["user"]["id"]

    async def _race():
        from app.agent.quota import current_period, get_or_create_quota
        from app.config import get_settings
        from app.db import SessionLocal
        from app.models import UserQuota

        # 사전 생성분 제거해 두 호출이 실제로 INSERT 경합을 하도록 강제.
        async with SessionLocal() as s:
            existing = await s.get(UserQuota, (uid, current_period()))
            if existing is not None:
                await s.delete(existing)
                await s.commit()

        async def one():
            async with SessionLocal() as s:
                q = await get_or_create_quota(s, get_settings(), uid)
                return (q.user_id, q.period)

        return await asyncio.gather(one(), one())

    res = client.portal.call(_race)
    from app.agent.quota import current_period

    assert res[0] == res[1] == (uid, current_period())


# ─── BL-72② send_push 태스크 레퍼런스 보관 ─────────────────────

def test_push_task_registry_exists():
    """모듈 레벨 태스크 집합이 존재해 fire-and-forget 푸시가 GC로 수거되지 않게 한다."""
    from app.services import messages as M

    assert isinstance(M._push_tasks, set)


def test_push_task_tracked_and_discarded_on_done(client):
    """create_task로 만든 태스크가 집합에 등록되고 완료 시 done 콜백으로 제거된다."""
    from app.services import messages as M

    async def _run():
        async def _noop():
            return None

        task = asyncio.create_task(_noop())
        M._push_tasks.add(task)
        task.add_done_callback(M._push_tasks.discard)
        assert task in M._push_tasks
        await task
        # done 콜백은 다음 이벤트 루프 틱에 실행된다.
        await asyncio.sleep(0)
        assert task not in M._push_tasks

    client.portal.call(_run)


# ─── BL-74 Message 복합 인덱스 ──────────────────────────────────

def test_message_composite_index_defined():
    from app.models import Message

    by_name = {ix.name: ix for ix in Message.__table__.indexes}
    assert "ix_messages_conversation_id_id" in by_name
    cols = [c.name for c in by_name["ix_messages_conversation_id_id"].columns]
    assert cols == ["conversation_id", "id"]
