# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 1. 프로젝트와 현재 상태

주의나라교회(성인 약 20명·학생 약 10명, 창립 약 10년)의 10주년 기념 홈페이지·모바일 앱·AI 행정 도우미. 마감 2027-06. PM 김호아.

- **틀 세팅 완료(2026-10-25)**: `landing/ server/ app/ infra/` 골격이 main에 병합됐다(서버 테스트 315·앱 테스트 176 통과, `flutter analyze` 0 오류, `flutter build web` 성공). 기능 구현은 이제부터다.
- 데모 배포 절차·수행 기록은 `docs/ops/데모-배포-절차.md`. 데모 URL(2026-10-25 완성): 랜딩 `https://church.makingax.com`, 앱 `https://church-app.makingax.com`, API `https://church-api.makingax.com`(세바스찬 터널 경유, 헬스 200). 보조로 pages.dev(`church-landing-dp7`, `church-app-40k`)도 유효. 남은 것은 OAuth·Turnstile 키와 Uptime Kuma 설정.
- `새 폴더/`는 빈 잔여 폴더다.

## 명령

> 정본은 `server/README.md`·`app/README.md`·`infra/README.md`.

```bash
# 인프라 (infra/ 에서)
cp .env.example .env
docker compose --env-file .env up -d                    # postgres·redis·uptime-kuma
docker compose --env-file .env --profile tunnel up -d   # + cloudflared (TUNNEL_TOKEN 필요)

# 서버 (server/ 에서)
uv sync
uv run alembic upgrade head
cp .env.example .env                                    # BOOTSTRAP_SYSADMIN_EMAILS 등 값 채우기
uv run uvicorn app.main:app --host 127.0.0.1 --port 8900   # API (헬스: /api/v1/health)
uv run python -m app.worker.main                        # 워커(별도 프로세스, 필수)
uv run pytest                                           # sqlite+fakeredis, DB 불필요

# 앱 (한글 경로 빌드 문제로 ASCII 정션 C:\dev\church 에서)
# 정션 C:\dev\church-app-wt (또는 C:\dev\church) 의 app/ 에서
C:\dev\flutter\bin\flutter analyze
C:\dev\flutter\bin\flutter run -d chrome --dart-define=API_BASE=http://127.0.0.1:8900
C:\dev\flutter\bin\flutter build web --release --dart-define=API_BASE=https://api.<도메인>
C:\dev\flutter\bin\flutter test

# 랜딩: landing/index.html 을 브라우저로 열기 (빌드 없음)
```

### 데모 재배포

- Mac mini: 저장소 `~/apps/church/repo`, launchd 라벨 `com.church.api`(8900)·`com.church.worker`, 로그 `~/apps/church/logs/`.
- Pages 프로젝트 2개: `church-landing`, `church-app`(브랜치 main). **wrangler 4.x는 `pages project create`가 오류라 `wrangler@3`을 쓴다.**

```bash
# Mac mini (SSH <맥미니계정>@192.168.0.51)
cd ~/apps/church/repo && git pull --ff-only && cd server && uv sync && uv run alembic upgrade head \
  && launchctl kickstart -k gui/$(id -u)/com.church.api && launchctl kickstart -k gui/$(id -u)/com.church.worker
# 이 PC: C:\dev\church\app 에서 flutter build web (위) 후
npx -y wrangler@3 pages deploy build\web --project-name church-app --branch main
npx -y wrangler@3 pages deploy landing --project-name church-landing --branch main
```

## 2. 문서 정본 순서 (충돌 시 앞이 이김)

1. `docs/PRD.md` (v0.4) — 범위·FR/NFR·데이터 모델·일정·미결 사항(14장). 결정을 바꾸면 1장 변경 이력에 행을 추가한다.
2. `docs/adr/` — 기술 결정 기록(ADR). 0001 확정(단 공개 웹 프론트 항목은 0002로 대체), 0002 **채택**(2026-10-25, 정적 랜딩 1페이지 + Flutter 단일 코드베이스).
3. `docs/security-네트워크-설계.md` — 보안·네트워크 요건(최우선).
4. `docs/nas-아카이브-설계.md` — NAS·자료 흐름.
5. `docs/benchmark-교회홈페이지.md` — 메뉴·역할·화면 적용안.
6. `docs/ops/*.txt` — 사람이 따라 하는 운영 절차서(순수 텍스트). 집 네트워크 전용 절차서는 `docs/ops/private/`에 두며 커밋하지 않는다(로컬·NAS 백업만).

`작업내역/작업내역.md`는 작업 누적 기록이며 전역 규칙대로 갱신한다. `docs/백로그.md`는 지금 하는 일·앞으로 할 일의 현황판이며 작업을 시작/끝낼 때 갱신한다(끝난 항목은 삭제하고 작업내역에 기록).

## 3. 확정된 결정 (다시 제안하지 말 것)

- **내부 사용이 제1 목적**. SEO·GEO·외부 유입 최적화와 수치 KPI는 비목표. 성공 기준은 정성(PRD 2.4).
- **보안·네트워크 최우선**: 원점 서버 비노출(Cloudflare Tunnel, 포트포워딩 없음), WAF·Access·Turnstile, 관리자 TOTP 2FA, 데이터 최소화. 상세는 security 문서.
- 교적부는 **선택 모듈(P2)**. 전화번호·주소 등 민감 정보는 저장하지 않는다. 시스템 관리자도 교적부를 관리한다(서로 아는 공동체).
- 역할: 방문자 / 성도 / 집사 / 담임목사 / 시스템 관리자 + 보조 조장·서기. 다중 역할 가능. 정회원은 역할이 아니라 `members.is_full_member` 플래그.
- 로그인: Kakao·Google·Apple 소셜 로그인(iOS는 Apple 필수) + 관리자 승인 큐(pending/approved/rejected). 승인 전에는 방문자 권한.
- 프론트(ADR 0002): 루트 도메인은 **정적 랜딩 1페이지**(순수 HTML/CSS, `landing/`, Cloudflare Pages, 서버·API 호출 없음, 변경은 PR). `app.<도메인>`은 **Flutter 웹 빌드**(`app/` 단일 코드베이스로 iOS·Android·웹). 관리자 콘솔도 Flutter 앱 안(역할별 노출). Next.js·shadcn/ui·`small-church-homepage-template`은 쓰지 않는다. 배포는 세바스찬 `deploy-web` 방식(Flutter 웹 → Pages, `--branch=main`) 재사용.
- Flutter 웹 비로그인은 공개 메뉴 5개(교회 소개 / 10년의 기록 / 예배와 말씀 / 공동체 / 소식), 로그인·승인 후 "교인 공간"(교인 기능). 네이티브 앱은 로그인 게이트이고 승인 교인만 탭 5개. 메신저는 앱 전용(웹 노출은 PRD Q18 미결). 권한은 Flutter 라우터 가드(UI)와 API 의존성(최종)에서 검사하며 서버가 최종 판단한다.
- 백엔드: `C:\개발\세바스찬`(Famulus) 포크 — FastAPI + PostgreSQL 16(pgvector) + Redis, API+워커 2프로세스, 모듈러 모놀리스. 앱·웹: 세바스찬 Flutter 앱 포크(iOS·Android·웹). AI: Ollama Gemma 4 12B 기본 + Claude API 폴백(제공자 추상화). Ollama Gemma 4 12B는 Mac mini에 이미 설치·실행 중이며 기본 `gemma4:12b-ctx8k`, 긴 문서는 `gemma4:12b-ctx16k`, 임베딩 `bge-m3`.
- NAS(Synology DS218, ARM, RAM 10GB[기본 2GB+증설 8GB]; Docker 패키지 설치됨)는 **저장·백업 전용**. 근거: (a) 간헐적으로 꺼져 상시 서비스 호스트로 부적합, (b) ARM CPU(RTD1296)라 Ollama Gemma 4 12B 등 AI 워커 불가·x86/arm64 이미지 호환·DSM Docker 패키지 업데이트 지연 위험, (c) 3-2-1 백업 원칙상 서버(정본)와 백업 저장소 분리. RAM 10GB·Docker 가용이므로 후속에 Uptime Kuma 2차 인스턴스나 읽기 전용 미러 같은 보조 역할은 검토 가능하다. 정본은 서버 스토리지+DB, NAS는 워커가 미러링하는 사본. NAS 외부 접속(DSM 웹)은 유지하되 통제한다. 초기 자료는 외장하드로 받아 일괄 적재.
- NAS DSM은 외부 포트(`<DSM외부포트>`) 유지, 자동 차단·기본 admin 비활성화 적용. 그 밖의 보안 설정 상태(재제안 금지 항목 포함)는 `CLAUDE.local.md` 참조(security 6.2·6.3).
- 모니터링 필수: Uptime Kuma + 외부 모니터, Telegram·Slack 알림.

## 4. 아키텍처 큰 그림

모노레포(틀 세팅 완료):

- `landing/` 정적 랜딩 1페이지(Cloudflare Pages) · `server/` FastAPI(`app/modules/*`에 도메인 모듈 9개: members·bulletins·church_events·prayers·cell_groups·assemblies·mirror·ai_admin·audit) · `app/` Flutter(iOS·Android·웹 — 공개 메뉴·교인 기능·관리자 콘솔, 웹 빌드는 Cloudflare Pages)
- `infra/` compose·PORTS.md·터널·백업·Uptime Kuma·적재 스크립트
- `design/` `content/` `docs/` `작업내역/`, `media/`(원본 파일 커밋 금지)

연동 원칙 5가지(PRD 7.5): 단일 API `/api/v1`, 단일 DB, 단일 인증(JWT·역할), OpenAPI에서 Dart 클라이언트 자동 생성(Flutter 웹·앱 공용, 랜딩은 API 호출 없음), 실시간·비동기는 Redis pub/sub·Stream 경유.

**세바스찬 재활용 표(PRD 7.6)를 새 모듈 작성 전에 반드시 확인한다.**
- 재사용: `auth/jwt`·`passwords`, `services/oauth_*`·`turnstile`, `ws/gateway`·`fanout`, `worker/main`·`scheduler`, `push/fcm`, `storage`, `agent/llm`·`embeddings`·`quota`, 메신저 테이블, 스킬 `restart-services`·`deploy-ios`·`deploy-web`(Flutter 웹 → Cloudflare Pages)
- 제거: family·vehicles·health·billing·초대코드

포트는 세바스찬(8800·5433·6380)과 충돌 금지: 이 프로젝트는 API 8900, PostgreSQL 5434, Redis 6381, Uptime Kuma 3901(PRD 10.2, 전부 127.0.0.1 바인드). 포트를 바꾸려면 `infra/PORTS.md`를 먼저 갱신한다.

## 5. 이 저장소의 작업 규칙

- 비공개 운영 값(맥미니 SSH 계정, DSM 외부 포트·보안 설정 상태)은 gitignore된 `CLAUDE.local.md`에 둔다. 공개 문서에는 마스킹 토큰만 쓴다.
- 모든 문서는 한국어. 전문 용어는 첫 등장 시 풀어쓴다. 수치를 넣을 때는 "가정"임을 표기하고, KPI 목표치를 만들어 넣지 않는다.
- 커밋 메시지는 변경의 "왜"를 한 줄로. 푸시는 PM만 한다.
- 공인 IP·DDNS 호스트명·포트포워딩 상세·계정명은 문서에 쓰지 않는다(security 문서는 `<DDNS>`로 마스킹). NAS LAN IP 192.168.0.3과 포트 번호는 허용.
- 교회 사진은 업로드 시 EXIF(GPS) 제거가 요건. 얼굴이 보이는 사진은 초상권 동의가 전제.
- 새 필드를 추가할 때는 "꼭 저장해야 하는가"를 먼저 묻는다(데이터 최소화).

## 6. 팀과 담당

| 이름 | 역할 | 담당 폴더 |
|---|---|---|
| 김호아 | PM·백엔드(BE)·인프라 | `server/` `app/` `infra/` `docs/` |
| 박정민 | UI/UX | `app/`(화면 설계) `landing/` |
| 박정훈 | 사진 자료 정리(Python 배치로 행사별 분류) | `content/` `infra/`(적재 스크립트 협업) |
| 박혜빈 | 이미지(로고·엠블럼·히어로·앱 아이콘) | `design/` |
| 최영균 | 홈페이지 내용 및 자료 정리 | `content/` `media/` 목록표 |

역할은 2026-12-06 킥오프에서 재배정(PRD 1장 v0.4.4).

## 7. 외부 참조

- 세바스찬: `C:\개발\세바스찬\README.md`, `CLAUDE.md`, `docs/data-model.md`, `infra/PORTS.md`
- PRD 형식 레퍼런스: `C:\개발\모두의 성경\PRD.md`
- 세바스찬 웹 배포 절차: `C:\개발\세바스찬\.claude\skills\deploy-web\SKILL.md`
- (참고만) 홈페이지 템플릿 GitHub `poohjyen/small-church-homepage-template` — ADR 0002로 미사용, 콘텐츠 구조만 참고
