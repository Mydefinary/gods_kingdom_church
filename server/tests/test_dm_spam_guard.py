"""IMP-33 — DM(대화) 요청 스팸 가드 테스트.

검증:
  - 정상 빈도(소량)는 그대로 통과.
  - 레이트리밋(분당) 초과 시 429 거절, 요청 미생성.
  - 팬아웃 버스트(짧은 창에 서로 다른 수신자 다수) 감지 시 429.
  - 즉시연결(allow_all_dm)·중복 pending 멱등은 카운트되지 않아 가드에 막히지 않음.

가드는 app.state.redis(fakeredis)로 슬라이딩 윈도우를 센다. 임계는 테스트에서
get_settings 의존성을 낮은 값으로 override해 빠르게 검증한다(실서버 기본은 넉넉).
"""
import pytest

from app.config import get_settings
from app.main import app


@pytest.fixture()
def low_thresholds():
    """가드 임계를 낮춰 테스트를 빠르게 만든다. 종료 시 override 해제."""
    base = get_settings()
    override = base.model_copy(update={
        "dm_guard_enabled": True,
        "dm_guard_per_minute": 3,
        "dm_guard_per_hour": 20,
        "dm_guard_fanout_window_sec": 60,
        "dm_guard_fanout_distinct": 3,
    })
    app.dependency_overrides[get_settings] = lambda: override
    try:
        yield override
    finally:
        app.dependency_overrides.pop(get_settings, None)


def _send(client, sender, target_id, **extra):
    return client.post(
        "/api/v1/dm-requests",
        headers=sender["headers"],
        json={"target_id": target_id, **extra},
    )


def test_normal_frequency_passes(client, make_user, low_thresholds):
    """소량(임계 미만) 요청은 정상 통과(201 pending)."""
    a = make_user("정상빈도")
    targets = [make_user(f"정상대상{i}") for i in range(2)]
    for t in targets:
        r = _send(client, a, t["user"]["id"])
        assert r.status_code == 201, r.text
        assert r.json()["status"] == "pending"


def test_rate_limit_per_minute_blocks(client, make_user, low_thresholds):
    """분당 상한(3) 초과 시 4번째부터 429, 요청은 만들어지지 않는다.

    팬아웃(distinct=3)과 겹치지 않도록 '같은 수신자에게 반복'이 아니라
    수신자 수를 팬아웃 임계 이하로 두되, 레이트가 먼저 걸리도록 임계를 맞춘다.
    여기서는 per_minute=3 < fanout_distinct=3 경계라, 4번째 서로다른 수신자는
    레이트(>=3)와 팬아웃(>=3) 둘 다 트립 — 어느 쪽이든 429면 통과.
    """
    a = make_user("레이트초과")
    targets = [make_user(f"레이트대상{i}") for i in range(4)]
    # 1~3번째: 통과
    for i in range(3):
        r = _send(client, a, targets[i]["user"]["id"])
        assert r.status_code == 201, f"{i}: {r.text}"
    # 4번째: 차단(429)
    r = _send(client, a, targets[3]["user"]["id"])
    assert r.status_code == 429, r.text

    # 차단된 요청은 생성되지 않았어야 한다 — 4번째 대상의 incoming은 비어 있음.
    r = client.get("/api/v1/dm-requests/incoming", headers=targets[3]["headers"])
    assert len(r.json()["requests"]) == 0


def test_fanout_burst_blocks(client, make_user, low_thresholds):
    """짧은 창에 서로 다른 수신자 다수(>=3) → 팬아웃 버스트로 429.

    레이트 영향을 배제하려고 per_minute를 크게(팬아웃만 트립되게) 다시 override.
    """
    override = low_thresholds.model_copy(update={
        "dm_guard_per_minute": 100,
        "dm_guard_per_hour": 100,
        "dm_guard_fanout_distinct": 3,
    })
    app.dependency_overrides[get_settings] = lambda: override

    a = make_user("팬아웃")
    targets = [make_user(f"팬아웃대상{i}") for i in range(4)]
    for i in range(3):
        r = _send(client, a, targets[i]["user"]["id"])
        assert r.status_code == 201, f"{i}: {r.text}"
    # 4번째 '서로 다른' 수신자 → 창 내 distinct 3 도달 → 차단.
    r = _send(client, a, targets[3]["user"]["id"])
    assert r.status_code == 429, r.text


def test_immediate_connect_not_counted(client, make_user, low_thresholds):
    """allow_all_dm 즉시연결은 신규 pending 생성이 아니므로 카운트되지 않는다.

    즉시연결을 임계 초과 횟수만큼 해도 이후 정상 pending 요청이 막히지 않아야 한다.
    """
    a = make_user("즉시연결자")
    # 임계(3)보다 많은 수의 allow_all 대상에게 즉시연결.
    for i in range(5):
        b = make_user(f"모두허용{i}")
        client.patch("/api/v1/me", headers=b["headers"], json={"allow_all_dm": True})
        r = _send(client, a, b["user"]["id"])
        assert r.status_code == 201, r.text
        assert r.json()["status"] == "connected"
    # 즉시연결은 카운트 안 됨 → 새 pending 요청은 정상 생성.
    c = make_user("오프대상")
    r = _send(client, a, c["user"]["id"])
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "pending"


def test_duplicate_pending_not_counted(client, make_user, low_thresholds):
    """중복 pending(멱등 반환)은 카운트되지 않는다 — 같은 대상 반복은 1건만 친다."""
    a = make_user("중복요청자")
    b = make_user("중복대상")
    # 같은 대상에 임계보다 많이 보내도 멱등 반환이라 1건만 기록 → 막히지 않음.
    for _ in range(5):
        r = _send(client, a, b["user"]["id"])
        assert r.status_code == 201, r.text
        assert r.json()["status"] == "pending"
    # 새 대상 2명까지는 여유(레이트 3) 안에서 통과.
    for i in range(2):
        c = make_user(f"중복추가{i}")
        r = _send(client, a, c["user"]["id"])
        assert r.status_code == 201, r.text


def test_disabled_guard_allows_all(client, make_user):
    """가드 비활성이면 임계 무관 모두 통과."""
    base = get_settings()
    override = base.model_copy(update={"dm_guard_enabled": False})
    app.dependency_overrides[get_settings] = lambda: override
    try:
        a = make_user("가드끔")
        for i in range(6):
            c = make_user(f"가드끔대상{i}")
            r = _send(client, a, c["user"]["id"])
            assert r.status_code == 201, r.text
    finally:
        app.dependency_overrides.pop(get_settings, None)
