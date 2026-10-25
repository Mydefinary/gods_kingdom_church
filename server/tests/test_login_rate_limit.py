"""BL-63: /auth/login·/auth/refresh 브루트포스 방어(레이트리밋) 테스트.

레이트리밋은 conftest에서 기본 비활성(0)이므로, 각 테스트가 get_settings()의
임계값을 임시로 켜서 검증하고 finally에서 원복한다(세션 스코프 client 오염 방지).
"""
import os
from contextlib import contextmanager

from app.config import get_settings


@contextmanager
def _limits(*, email: int = 0, ip: int = 0, refresh: int = 0):
    s = get_settings()
    old = (s.login_rate_per_email_min, s.login_rate_per_ip_min, s.refresh_rate_per_ip_min)
    s.login_rate_per_email_min = email
    s.login_rate_per_ip_min = ip
    s.refresh_rate_per_ip_min = refresh
    try:
        yield
    finally:
        (
            s.login_rate_per_email_min,
            s.login_rate_per_ip_min,
            s.refresh_rate_per_ip_min,
        ) = old


def _login(client, email, headers=None):
    return client.post(
        "/api/v1/auth/login",
        json={"email": email, "password": "whatever-wrong", "device": {"platform": "test"}},
        headers=headers or {},
    )


def test_login_sixth_attempt_is_429(client):
    """이메일별 5회/분 초과(6회째) → 429. (자격증명 검증 전에 카운트되어 미가입 이메일도 429)"""
    email = f"rl-{os.urandom(4).hex()}@example.com"
    with _limits(email=5, ip=0):
        for _ in range(5):
            r = _login(client, email)
            assert r.status_code == 401, r.text  # 시도는 카운트되지만 자격증명 실패
        r = _login(client, email)
        assert r.status_code == 429, r.text
        assert "잠시" in r.json()["detail"]


def test_other_email_and_ip_unaffected_after_429(client):
    """한 이메일이 429가 되어도 다른 이메일은 정상. 한 IP가 429여도 다른 IP는 정상."""
    # 이메일 축 격리(IP 비활성)
    email_a = f"rl-a-{os.urandom(4).hex()}@example.com"
    email_b = f"rl-b-{os.urandom(4).hex()}@example.com"
    with _limits(email=3, ip=0):
        for _ in range(3):
            assert _login(client, email_a).status_code == 401
        assert _login(client, email_a).status_code == 429   # A 초과
        assert _login(client, email_b).status_code == 401   # B는 여전히 정상

    # IP 축 격리(이메일 비활성) — CF-Connecting-IP로 서로 다른 IP 시뮬레이션
    with _limits(email=0, ip=3):
        ip1 = {"CF-Connecting-IP": "10.0.0.1"}
        ip2 = {"CF-Connecting-IP": "10.0.0.2"}
        email = f"rl-ip-{os.urandom(4).hex()}@example.com"
        for _ in range(3):
            assert _login(client, email, ip1).status_code == 401
        assert _login(client, email, ip1).status_code == 429   # IP1 초과
        assert _login(client, email, ip2).status_code == 401   # IP2는 정상


def test_rate_limit_fail_open_when_redis_down(client):
    """Redis 접근 실패 시 fail-open — 레이트리밋을 건너뛰고 로그인 처리를 계속한다."""
    class _BoomRedis:
        async def incr(self, *a, **k):
            raise RuntimeError("redis down")

        async def expire(self, *a, **k):
            raise RuntimeError("redis down")

    email = f"rl-boom-{os.urandom(4).hex()}@example.com"
    original = client.app.state.redis
    client.app.state.redis = _BoomRedis()
    try:
        with _limits(email=1, ip=1):
            # 임계(1) 초과로 여러 번 시도해도 429가 아니라 정상 처리(401)로 통과해야 한다.
            for _ in range(3):
                r = _login(client, email)
                assert r.status_code == 401, r.text
    finally:
        client.app.state.redis = original
