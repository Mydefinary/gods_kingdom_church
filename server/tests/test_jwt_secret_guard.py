"""BL-64: 기본 JWT 시크릿 판정(Settings.is_default_jwt_secret) 테스트."""
from app.config import Settings


def test_is_default_jwt_secret_true_for_placeholder():
    assert Settings(jwt_secret="dev-secret-change-me").is_default_jwt_secret() is True


def test_is_default_jwt_secret_false_for_real_secret():
    assert Settings(jwt_secret="a-strong-random-production-secret").is_default_jwt_secret() is False
