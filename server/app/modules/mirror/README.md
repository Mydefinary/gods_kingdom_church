# NAS 미러링 (mirror)

서버 스토리지(정본) → NAS(사본) 역방향 미러 작업(`mirror_jobs`: 상태·재시도·마지막 오류)을 관리한다. 큐는 Redis Stream(`settings.mirror_stream`). NAS가 꺼져 있으면 queued로 두고 재시도한다. 구현됨: 작업 목록·상태별 건수(시스템 관리자, FR-ADM-07), 워커 스텁(`worker.py`). TODO: 서버→NAS 접근 방식 결정(PRD Q13) 후 복사·SHA-256 재검증·`media_assets.mirror_status` 갱신, 월 1회 정합성 검사(FR-EVT-09).
