# infra/backup — DB 백업 설계

정본은 `docs/nas-아카이브-설계.md` 5·6장, `docs/security-네트워크-설계.md` 6.5. 스크립트 본체는 후속(TODO)이다.

## 흐름

```
매일 (launchd/cron, 새벽)
  pg_dump (custom 형식) → 암호화 → server/storage/backup/church-YYYY-MM-DD.dump.enc
        │                         (Mac mini 사본, 최근 N일 보관 — N은 구현 때 결정)
        └─ 워커 미러링 ─→ NAS  church/90_백업/db/   (NAS가 꺼져 있으면 큐에서 재시도)
```

- 글 본문·메타데이터의 마크다운/JSON 내보내기는 같은 시점에 `church/90_백업/content/`로 보낸다.
- 서버·앱 홈페이지는 NAS 상태와 무관하게 동작한다. 백업 미러링 실패는 알림(Telegram/Slack)만 낸다.
- 3-2-1 원칙: 서버(정본) / NAS(사본) / Hyper Backup 오프사이트(`church`만).
- 분기 1회 복원 리허설: 임시 DB에 `pg_restore` 후 행 수와 주요 테이블을 확인한다.

## TODO (후속)

- [ ] `backup.sh`: 세바스찬 `infra/backup/backup.sh` 포크. 컨테이너 `church-postgres-1`에 `pg_dump`, 비밀번호는 `infra/.env`에서 읽는다.
- [ ] 암호화 방식(age/gpg)과 키 보관 위치 결정. 키는 저장소·NAS에 평문으로 두지 않는다.
- [ ] 보관 주기 정리(로컬 N일, NAS N개월).
- [ ] 서버→NAS 전송 방식(SMB 마운트 vs rsync): PRD Q13 확정 후 구현.
- [ ] 복원 스크립트와 리허설 절차 문서화.
