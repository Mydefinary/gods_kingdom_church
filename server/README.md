# server — 주의나라교회 API (FastAPI)

세바스찬(Famulus) 서버를 포크해 교회 도메인으로 줄이고 바꾼 백엔드다. Python 3.12 + FastAPI + SQLAlchemy(async) + Alembic + PostgreSQL 16(pgvector) + Redis를 쓰고, `uv`로 관리한다. 프로세스는 **API**와 **워커** 두 개이며 둘 다 떠 있어야 한다. API는 메시지를 Redis Stream(`ai:jobs`)에 넣기만 하고, 봇 응답·알림 스케줄러는 워커가 처리한다.

포트는 같은 Mac mini에서 도는 세바스찬(8800/5433/6380)과 겹치지 않게 **API 8900 · PostgreSQL 5434 · Redis 6381**을 쓴다. 전부 127.0.0.1에만 바인드한다(정본은 `infra/PORTS.md`).

## 실행 명령

```bash
cd server
cp .env.example .env              # 값 채우기(시크릿은 .env에만, 커밋 금지)
uv sync                           # 의존성 설치
uv run alembic upgrade head       # 스키마 적용(PostgreSQL 5434, pgvector 확장 필요)
uv run uvicorn app.main:app --host 127.0.0.1 --port 8900   # API
uv run python -m app.worker.main  # 워커(봇 응답·생일/기도 알림 스케줄러) — 별도 프로세스, 필수
uv run pytest                     # 전체 테스트(DB·Redis 불필요: sqlite + fakeredis)
uv run python tests/e2e_smoke.py  # 실서버 E2E(API+워커+PG+Redis, E2E_ADMIN_EMAIL/PASSWORD 필요)
```

- 테스트는 `tests/conftest.py`가 import 전에 `DATABASE_URL`을 sqlite로, Redis를 fakeredis로 바꾸고 실서버 `.env`의 키를 빈 값으로 덮어쓴다. 새 설정 키가 실제 외부 호출을 일으키면 conftest의 env override 목록에 추가한다.
- 운영은 `DEV_CREATE_ALL=false`로 두고 스키마 변경은 Alembic으로만 한다. 마이그레이션은 `alembic/versions/0001_initial_church_schema.py` 하나에서 시작한다(세바스찬 이력 미승계).
- 최초 관리자: `.env`의 `BOOTSTRAP_SYSADMIN_EMAILS`에 넣은 이메일로 가입하면 자동 승인 + `sysadmin` 역할을 받는다. 그 뒤 승인 큐(`/api/v1/members/signup-queue`)로 다른 교인을 승인한다.

## 구조

```
app/
  main.py            FastAPI 앱·라우터 등록·CORS(CORS_ALLOW_ORIGINS)
  config.py          설정(전부 환경변수, 기본값은 로컬 개발용)
  api/               코어 REST(세바스찬 승계): auth·users·conversations·messages·attachments·dm_requests·blocks·feedback·quota
  api/deps.py        인증 의존성 + require_roles(...)·승인 사용자 검사(서버가 최종 판단)
  modules/           교회 도메인 모듈(모듈러 모놀리스) — 각 router.py·models.py·README.md
    members bulletins church_events prayers cell_groups assemblies mirror ai_admin audit
  models/            코어 테이블(base.py: Base·ULID), 파일 끝에서 모듈 모델을 등록
  agent/             LLM 제공자 추상화(llm.py: Ollama 기본 + Claude 폴백)·봇 루프·quota·embeddings·guard
  ws/ push/ storage.py services/ domain/ worker/
```

## 앱과의 계약(프로필)

`GET /api/v1/me`(별칭 `GET /api/v1/auth/me`)는 `approval_status`(pending/approved/rejected), `roles`(문자열 배열, 미승인은 `["visitor"]`), `is_full_member`(bool)를 항상 포함한다(`tests/test_members.py`가 고정). 가입(이메일·소셜 최초 로그인)은 `approval_status=pending`으로 시작하고, 승인 전에는 메신저·교인 기능 API가 403이다. 승인/거절은 `POST /api/v1/members/{user_id}/approve|reject`(담임목사·시스템 관리자)다. 경로의 id는 계정(users.id)이다. 승인 전에는 교인(members) 행이 없기 때문이다.

## 가입 → 승인 흐름(이메일+비밀번호)

소셜 로그인(Kakao·Google·Apple) 키 발급 전에는 이메일+비밀번호 가입이 기본 경로다. 초대코드는 없다.

1. `POST /api/v1/auth/register` `{email, password(8~128자), nickname, timezone?, turnstile_token?}` → 201 `{user, bot_conversation_id}`. `nickname`은 **교회에서 부르는 이름(표시 이름)** 이고, 승인 때 교인 이름의 기본값이 된다(필드명은 API 호환용으로 유지). 계정은 `approval_status=pending`(방문자 권한)으로 시작한다.
2. `POST /api/v1/auth/login` `{email, password, device:{platform}, use_cookie?}` → `{access_token, device_id, user, refresh_token}`(웹 `use_cookie=true`면 refresh는 HttpOnly 쿠키). **이메일 미인증이어도 로그인은 된다** — 권한은 승인 상태가 가른다(`tests/test_signup_flow.py`가 고정).
3. 승인 전 `GET /api/v1/auth/me`는 `approval_status: "pending"`, `roles: ["visitor"]`, `is_full_member: false`이고 교인 기능 API(메신저·기도 등)는 403이다.
4. 시스템 관리자·담임목사가 `GET /api/v1/members/pending`(id·nickname·email·created_at, 이메일은 sysadmin만 전체·담임목사는 마스킹)으로 대기 목록을 보고 `POST /api/v1/members/{id}/approve`(body `{}` 또는 `{member_id|name, roles}`)로 승인한다. 승인되면 교인(members) 행이 생기고 `/me`가 `approved`·`["member"]`로 바뀐다.

데모처럼 `TURNSTILE_SECRET`이 비어 있으면 봇 검증을 건너뛰고, `RESEND_API_KEY`가 비어 있으면 인증 메일은 보내지 않는다(경고 로그만, 가입은 성공). 가입 로그에는 계정 id와 메일 발송 여부만 남긴다(이메일·이름 미기록).

## 세바스찬에서 제거·유지한 것

| 구분 | 유지(재사용) | 제거 |
|---|---|---|
| 인증 | `auth/jwt.py`·`passwords.py`, `api/auth.py`(이메일 보조 가입·로그인·refresh 쿠키·비밀번호 재설정·탈퇴), `services/oauth_kakao·google·apple.py`, `turnstile.py`, `email.py`, `account_deletion.py`(교회 테이블 기준으로 재작성) | 초대코드 게이트(`INVITE_*`, `oauth_allow_signup`) → **가입 승인 큐**로 대체, 체험·요금제 연동 |
| 메신저 | `ws/`(gateway·fanout·protocol), `api/conversations·messages·attachments·dm_requests·blocks·feedback.py`, `services/messages·reactions·dm_spam_guard.py`, `push/fcm.py`, `storage.py`, `domain/images.py`, `api/users.py`(사용자 검색·프로필 사진만 `contacts.py`에서 분리) | 연락처(`contacts`), 개인 QR 명함(`card_*`·`qr_token` — 전화번호 등 저장), 비서 노트, 대화별 다중 비서 |
| AI | `agent/llm.py`(제공자 ollama/anthropic로 재작성), `embeddings.py`, `quota.py`, `guard.py`, `summary.py`, `loop.py`(도구·라우팅 없는 최소 봇), `services/bot.py`(도우미 봇 1개), `api/quota.py` | 비서 라우팅·템플릿·마켓(`assistants`, `assistant_market`, `admin_templates`, `user_assistants`, `assistant_settings`), 도구 전부(`agent/tools/`: 웹·유튜브·GitHub·날씨·OCR 등), 자가학습 메모리·그래프RAG·Hive, GLM 제공자, MCP(`mcp/`, `connections`, `mcp_client`) |
| 워커 | `worker/main.py`(큐 소비·lease·xautoclaim·동시성), `heartbeat.py`, `scheduler.py`(교인 생일 축하·기도 알림으로 재작성), `domain/reminders·schedule·timeutil·birthdays.py` | 야간 사전계산(`precompute.py`), 복약·일정·정기업무·캘린더 동기화 디스패치 |
| 도메인 | — (교회 모듈로 신설) | 가족·가계도(`family`, `genealogy`), 차량, 건강·복약(`api/health.py`), 할일·개인 일정(`tasks`, `events`), 정기업무(`standing`), 대시보드, 내보내기, 구글 캘린더(`calendar`, `google_calendar`, `calendar_crypto`), 공개 포트폴리오(`public_pages`), mt_demo, 과금·구독(`billing/`, 그룹 결제 `groups.py`) |
| 기타 | Dockerfile(3.12·8900), alembic 설정 | 기존 마이그레이션 50여 개(초기 1개로 재생성), `scripts/`(R2 백업 업로드 등 — 백업은 `infra/`에서 다룸), 비밀·토큰 파일(`.env*`, GCP 서비스 계정 키, `mt_demo_tokens.json`), `storage/` |
