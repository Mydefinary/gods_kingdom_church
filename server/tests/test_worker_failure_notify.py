"""BL-70 워커 실패 시 사용자 안내 + 봇 상태 복구(_notify_job_failure)."""


def test_notify_job_failure_posts_error_message(client, make_user):
    """에이전트 루프 밖 실패 시 대화에 에러 안내 봇 메시지가 저장된다."""
    u = make_user()
    conv_id = u["bot_conversation_id"]

    async def _run():
        from app.config import get_settings
        from app.db import SessionLocal
        from app.main import app
        from app.worker.main import ERROR_MESSAGE, _notify_job_failure

        redis = app.state.redis
        async with SessionLocal() as session:
            await _notify_job_failure(
                session, redis, get_settings(),
                {"conversation_id": conv_id, "user_id": u["user"]["id"], "message_id": None},
            )
        return ERROR_MESSAGE

    err = client.portal.call(_run)

    # 대화 메시지 목록에 에러 안내가 봇 발신으로 남아야 한다.
    r = client.get(f"/api/v1/conversations/{conv_id}/messages", headers=u["headers"])
    assert r.status_code == 200, r.text
    texts = [(m.get("content") or {}).get("text") for m in r.json()["messages"]]
    assert err in texts


def test_notify_job_failure_swallows_bad_conversation(client, make_user):
    """존재하지 않는 대화·누락 필드여도 예외를 전파하지 않는다(이중 실패 격리)."""
    u = make_user()

    async def _run():
        from app.config import get_settings
        from app.db import SessionLocal
        from app.main import app
        from app.worker.main import _notify_job_failure

        redis = app.state.redis
        async with SessionLocal() as session:
            # conversation_id 누락 → 조용히 반환
            await _notify_job_failure(session, redis, get_settings(), {})
            # 존재하지 않는 대화 → 내부 예외를 삼킨다
            await _notify_job_failure(
                session, redis, get_settings(),
                {"conversation_id": "conv_does_not_exist", "message_id": None},
            )
        return True

    assert client.portal.call(_run) is True
