# 주의나라교회 10주년 프로젝트

주의나라교회(성인 약 20명·학생 약 10명, 창립 약 10년)의 10주년 기념 홈페이지·모바일 앱·AI 행정 도우미를 만드는 저장소입니다. 루트 도메인은 정적 랜딩 1페이지, 교인 기능은 Flutter 앱·웹, 서버는 FastAPI(세바스찬 포크)이며 Mac mini에서 Cloudflare Tunnel로만 노출합니다. 내부 사용이 제1 목적이고 마감은 2027-06입니다.

## 디렉토리

| 경로 | 내용 | 상태 |
|---|---|---|
| `landing/` | 정적 랜딩 1페이지(Cloudflare Pages) | 초안 |
| `app/` | Flutter 앱(iOS·Android·웹) | 예정 |
| `server/` | FastAPI API + 워커 | 예정 |
| `infra/` | compose·PORTS.md·터널·백업 | 초안 |
| `design/` | 디자인 시안 | 폴더 |
| `content/` | 원고·연혁·FAQ | 폴더 |
| `media/` | 행사 목록표(원본 파일은 커밋 금지) | 폴더 |
| `docs/` | PRD·ADR·보안·NAS·운영 문서 | 있음 |
| `작업내역/` | 작업 누적 기록 | 있음 |

## 문서 정본 순서 (충돌 시 앞이 이김)

1. [`docs/PRD.md`](docs/PRD.md)
2. [`docs/adr/`](docs/adr/)
3. [`docs/security-네트워크-설계.md`](docs/security-네트워크-설계.md)
4. [`docs/nas-아카이브-설계.md`](docs/nas-아카이브-설계.md)
5. [`docs/benchmark-교회홈페이지.md`](docs/benchmark-교회홈페이지.md)
6. `docs/ops/*.txt`

## 시작하기

server·app 명령은 PRD 기준 초안이며 해당 README가 생기면 그쪽이 우선합니다.

```bash
# 인프라 (사용 가능)
cd infra && cp .env.example .env
docker compose --env-file .env up -d

# 서버 (예정)
cd server && uv sync && uv run alembic upgrade head
uv run uvicorn app.main:app --port 8900

# 앱 (예정, ASCII 정션 경로 C:\dev\church 에서)
C:\dev\flutter\bin\flutter run -d chrome --dart-define=API_BASE=http://127.0.0.1:8900

# 랜딩: landing/index.html 을 브라우저로 열기
```

자세한 명령은 [`CLAUDE.md`](CLAUDE.md)의 "명령 (초안)" 절, 포트는 [`infra/PORTS.md`](infra/PORTS.md).

## 팀

| 이름 | 역할 | 담당 |
|---|---|---|
| 김호아 | PM·호스팅·시스템 개발 | `server/` `app/` `infra/` `docs/` |
| 박정훈 | 백엔드·자료 수집 | `server/` `content/` |
| 박정민 | UI/UX | `app/`(화면 설계) `landing/` |
| 박혜빈 | 이미지 디자인 | `design/` |
| 최영균 | 영상·이미지 취합 | `media/` 목록표 |
