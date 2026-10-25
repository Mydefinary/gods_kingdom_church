"""NAS 미러링 워커 스텁 (FR-EVT-03).

TODO(Phase 1, PRD Q13 결정 후): 서버→NAS 접근 방식(SMB 마운트 / rsync over SSH)을 정하고
`mirror_once`에서 queued 작업을 꺼내 복사 → SHA-256 재검증 → media_assets.mirror_status 갱신.
NAS가 꺼져 있으면 작업을 queued로 두고 next_attempt_at만 미뤄 재시도한다(홈페이지·앱 무영향).
"""
import logging

from app.config import Settings

logger = logging.getLogger(__name__)


def mirror_enabled(settings: Settings) -> bool:
    return bool(settings.nas_mirror_root.strip())


async def mirror_once(settings: Settings) -> int:
    """미러 작업 1회 처리. 처리 건수 반환. 현재는 스텁(0)."""
    if not mirror_enabled(settings):
        return 0
    logger.info("mirror_once: 아직 구현되지 않음(스텁)")
    return 0
