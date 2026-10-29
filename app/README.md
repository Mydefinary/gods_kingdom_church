# 주의나라교회 앱 (`app/`)

주의나라교회 10주년 프로젝트의 Flutter 단일 코드베이스(iOS·Android·웹). 세바스찬(Famulus) Flutter 앱을 포크해 교회용으로 줄였다. 범위와 결정은 `docs/PRD.md` 5·7장, `docs/adr/0002-공개-웹-프론트-재검토.md`, `docs/benchmark-교회홈페이지.md` 5장이 정본이다.

- 상태관리 Riverpod, 라우팅 go_router(라우터 가드), 디자인 KRDS 테마(`lib/core/theme/krds_theme.dart`).
- 현재 단계: **골격(placeholder)**. 공개 메뉴·교인 탭 화면은 제목과 "준비 중"만 보인다.

## 1. 실행·빌드

한글 경로에서 Flutter가 오동작하므로 **정션 경로**에서 실행한다. Flutter SDK는 PATH에 없어 전체 경로로 부른다.

```powershell
# 최초 1회: 정션 생성(이미 있으면 생략). <저장소 루트>는 이 README가 있는 app/의 상위 폴더.
New-Item -ItemType Junction -Path C:\dev\church-app-wt -Target "<저장소 루트>"

cd C:\dev\church-app-wt\app
C:\dev\flutter\bin\flutter.bat pub get
C:\dev\flutter\bin\flutter.bat analyze
C:\dev\flutter\bin\flutter.bat test
C:\dev\flutter\bin\flutter.bat run -d chrome --dart-define=API_BASE=http://127.0.0.1:8900
C:\dev\flutter\bin\flutter.bat build web          # 산출물 build/는 커밋하지 않음(.gitignore)
C:\dev\flutter\bin\flutter.bat build apk          # Android SDK 필요
# iOS는 Mac + Xcode 필요(세바스찬 deploy-ios 절차 재사용 예정)
```

### dart-define 목록

| 키 | 기본값 | 용도 |
|---|---|---|
| `API_BASE` | `http://127.0.0.1:8900` | API 주소. WebSocket은 같은 호스트에서 http→ws로 변환(경로는 세바스찬과 동일). 포트는 PRD 10.2 |
| `GOOGLE_WEB_CLIENT_ID` / `GOOGLE_IOS_CLIENT_ID` | 빈 값 | 구글 로그인. 비면 버튼 비활성 |
| `KAKAO_NATIVE_APP_KEY` / `KAKAO_JS_KEY` | 빈 값 | 카카오 로그인. 비면 버튼 비활성 |
| `APPLE_SIGN_IN_DISABLED` | `false` | 애플 로그인 임시 끄기 |
| `TURNSTILE_SITE_KEY` / `TURNSTILE_BASE_URL` | 빈 값 / `http://localhost/` | 봇 차단 위젯. 사이트 키가 비면 위젯 미표시 |

키·토큰은 코드에 하드코딩하지 않고 dart-define으로만 주입한다.

## 2. 기능 표

| 구분 | 기능 | 위치 | 비고 |
|---|---|---|---|
| 유지 | 앱 셸·반응형 프레임 | `lib/app/` | 라우터·하단 탭을 교회용으로 재구성 |
| 유지 | 공통 코어 | `lib/core/` | API·WebSocket 클라이언트, 토큰 저장, 테마, 앱 잠금 |
| 유지 | 소셜 로그인 3종 + 이메일(보조) | `lib/features/auth` | 카카오·구글·애플(iOS는 애플 필수) |
| 유지 | 온보딩 | `lib/features/onboarding` | 문구를 메신저·기도·조 모임 안내로 교체 |
| 유지 | 내 정보·설정 | `lib/features/profile` | 요금제·QR·DM 요청·구글 캘린더 항목 제거 |
| 유지 | 관리자 | `lib/features/admin` | 관리자 홈(placeholder) 추가, 세바스찬 비서 템플릿 화면은 보류 |
| 유지 | 메신저(채팅) | `lib/features/chat` | 앱 전용. 새 대화 시작 버튼 제거(연락처 의존), 그룹 멤버 화면은 contacts에서 이동 |
| 유지 | 홈 | `lib/features/home` | 가족 대시보드 → 홈 placeholder(소식·주보·설교) |
| 유지 | 약관 | `lib/features/legal` | 세바스찬 문안 제거, "초안 준비 중" placeholder |
| 제거 | 기록(가계도·차량·건강) | `features/records` | |
| 제거 | 결제·요금제 | `features/billing` | |
| 제거 | AI 비서 디렉터리·마켓·연결 | `features/assistants` | AI 행정 도우미는 Phase 3에 별도 설계 |
| 제거 | 연락처·QR·DM 요청·그룹 만들기 | `features/contacts` | |
| 제거 | 개인 일정·캘린더 | `features/schedule` | |
| 제거 | 가족 대시보드 | `features/dashboard`, `home/home_dashboard_screen.dart` | |
| 추가 | 공개 메뉴 5개 | `lib/features/public` | 교회 소개 / 10년의 기록 / 예배와 말씀 / 공동체 / 소식 |
| 추가 | 기도 | `lib/features/prayer` | placeholder |
| 추가 | 조 모임 | `lib/features/cell_groups` | placeholder |
| 추가 | 공동의회 | `lib/features/assembly` | placeholder |
| 추가 | 정회원 모임·교인 명부 | `lib/features/members` | placeholder(교인 명부는 후속 선택 모듈) |
| 추가 | 가입 승인 상태 안내 | `lib/features/auth/approval_status_screen.dart` | pending / approved / rejected |
| 추가 | 역할·가드 | `lib/core/auth/roles.dart`, `lib/app/route_guard.dart` | 아래 3장 |
| 추가 | 더보기 탭 | `lib/app/more_screen.dart` | 공동의회·정회원·교인 명부·내 정보·설정·관리자 |

## 3. 라우팅과 권한

`lib/app/route_guard.dart`의 `churchRedirect`가 PRD 7.3 표를 구현한다. 단위 테스트는 `test/unit/route_guard_test.dart`.

| 상태 | 웹(Flutter 웹) | 네이티브 앱 |
|---|---|---|
| 비로그인 | 공개 메뉴 5개(`/`→`/about`) + 로그인 버튼 | 로그인 게이트 |
| 승인 대기·거절 | 공개 메뉴 + 가입 상태 화면(`/approval`) | 가입 상태 화면만 |
| 승인 교인 | 공개 메뉴 + 교인 탭(메신저 숨김) | 하단 탭 5개: 홈/메신저/기도/조 모임/더보기 |
| 담임목사·시스템 관리자 | 위 + 관리자(`/admin`) | 위 + 관리자 |

- 역할(`Role`): visitor / member / deacon / pastor / sysadmin + 보조 leader / clerk. 다중 역할. 정회원은 역할이 아니라 `is_full_member` 플래그.
- 서버 응답(`/me`, 로그인 응답의 `user`)에서 `approval_status`·`roles`·`is_full_member`를 읽는다고 **가정**했다(서버 계약 확정 전). 값이 없거나 모르는 값이면 방문자·승인 대기로 해석한다(fail-closed). 그래서 세바스찬 서버에 붙이면 로그인 후 "승인 대기" 화면이 뜬다.
- 라우터 가드는 UI 검사일 뿐이고 최종 판단은 서버 API다(FR-AUTH-06).

## 4. TODO

- [ ] **iOS 번들 ID**: `ios/Runner.xcodeproj`의 `PRODUCT_BUNDLE_IDENTIFIER`를 `kr.godskingdom.church`(placeholder)로 문자열만 바꿨다. Mac·Xcode에서 빌드 검증 안 함. PM이 ID 확정 → Apple Developer에서 App ID 등록·Sign in with Apple capability·서명(DEVELOPMENT_TEAM은 세바스찬 값 그대로) 확인 필요.
- [ ] **Android applicationId**: `kr.godskingdom.church` placeholder. PM 확정 후 교체, 릴리스 서명 키 설정(지금은 debug 서명).
- [ ] **macOS**: 번들 ID만 바꿈. `PRODUCT_NAME = sebastian`과 `sebastian.app` 참조는 Xcode 프로젝트 변경 위험으로 그대로 둠(macOS 빌드는 범위 밖).
- [ ] **OAuth 식별자**: `ios/Runner/Info.plist` URL Scheme(구글 reversed client ID, `kakao<앱키>`)와 `web/index.html`의 `google-signin-client_id`는 `TODO_REPLACE`. 교회용 구글·카카오 앱 등록 후 교체.
- [ ] **Firebase**: 원본에 `firebase_options.dart`·`google-services.json`·`GoogleService-Info.plist`가 없었다(푸시 FCM은 서버 쪽). 앱 푸시 도입 시 새로 생성.
- [ ] **서버 계약**: `approval_status`·`roles`·`is_full_member` 필드, 14세 미만 보호자 동의 단계. 앱의 초대코드 흐름은 제거했고 이메일 회원가입(이름·이메일·비밀번호·필수 동의 2개 → 자동 로그인 → `/approval`)이 들어갔다. 소셜 신규 가입의 필수 동의 수집은 초대코드 다이얼로그와 함께 빠졌으므로 OAuth 키 발급 시 다시 설계한다.
- [ ] **메신저 새 대화**: contacts 제거로 1:1·그룹 대화 시작 버튼이 없다. 교인 명부·조 편성 기반 생성으로 대체(FR-MSG-01·02).
- [ ] **약관·개인정보처리방침** 정식 문안(PRD NFR-06).
- [ ] **로고**: `assets/images/logo_placeholder.png`(임시 십자가) → 박혜빈 시안으로 같은 파일명 교체. 런처·웹 아이콘은 Flutter 기본 아이콘 그대로.
- [ ] 퀵메뉴·첫 화면 히어로(FR-WEB-01·05), 글자 크기 3단계(FR-WEB-09), PWA 설치 점검.
- [ ] Flutter 웹 첫 로딩·글자 확대·스크린리더 실측(PRD Q17). `lib/app/responsive_frame.dart`가 넓은 화면을 460px 폭으로 고정하므로 PC 레이아웃(관리자 콘솔 등)은 별도 설계 필요.
- [ ] 화면 문구 일부(공개 메뉴·placeholder·승인 안내)는 한국어 하드코딩. 필요 시 l10n(ARB)로 이동. en/ja ARB는 세바스찬에서 이어받아 유지 중.
