"""IMP-05 첨부 소프트삭제 헬퍼 — 쿼터 초과분 정리.

정책:
- 사용자의 hidden_at IS NULL 첨부 중 오래된 것(created_at ASC)부터 hidden_at을 설정해
  누적 사용량이 (quota_bytes - headroom) 아래로 내려올 때까지 반복한다.
- 실제 스토리지 파일은 삭제하지 않는다(소프트 삭제 — 복구 여지 유지).
- hidden_at이 설정된 첨부는 사용량 집계(SUM size_bytes)에서 제외되므로
  다음 업로드 시 쿼터 검사가 통과된다.
- 이 함수는 명시적 정리 경로(업로드 직전 소프트삭제 옵션)에서만 호출된다.
  무단 자동 삭제로 사용자 데이터가 예고 없이 사라지는 일은 없다.

사용량 집계는 hidden_at IS NULL 행의 size_bytes 합계만 사용한다.
"""

import datetime as dt

from sqlalchemy import select, func
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import Attachment


def _utcnow() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


async def used_bytes_visible(session: AsyncSession, uploader_id: str) -> int:
    """hidden_at IS NULL 첨부의 누적 size_bytes 합계 (숨김 제외)."""
    result = await session.execute(
        select(func.coalesce(func.sum(Attachment.size_bytes), 0)).where(
            Attachment.uploader_id == uploader_id,
            Attachment.hidden_at.is_(None),
        )
    )
    return int(result.scalar_one())


async def hide_oldest_until_under_quota(
    session: AsyncSession,
    uploader_id: str,
    quota_bytes: int,
    headroom_bytes: int = 0,
) -> list[str]:
    """quota_bytes - headroom_bytes 아래로 사용량이 줄 때까지 가장 오래된 첨부를 숨긴다.

    Returns:
        숨김 처리된 attachment id 목록 (없으면 빈 리스트).
    """
    if quota_bytes <= 0:
        # 무제한 플랜: 정리 불필요
        return []

    target = quota_bytes - headroom_bytes
    hidden_ids: list[str] = []

    # 오래된 순으로 visible 첨부 목록 조회
    rows = (
        await session.execute(
            select(Attachment)
            .where(
                Attachment.uploader_id == uploader_id,
                Attachment.hidden_at.is_(None),
            )
            .order_by(Attachment.created_at.asc())
        )
    ).scalars().all()

    used = sum(int(r.size_bytes or 0) for r in rows)
    now = _utcnow()

    for att in rows:
        if used <= target:
            break
        att.hidden_at = now
        used -= int(att.size_bytes or 0)
        hidden_ids.append(att.id)

    if hidden_ids:
        await session.flush()  # caller이 commit 책임

    return hidden_ids
