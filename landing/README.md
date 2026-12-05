# landing — 정적 랜딩 1페이지

루트 도메인용 순수 HTML + 인라인 CSS 1페이지입니다(ADR 0002). 외부 JS·서버·API 호출이 없습니다. 웹폰트(Pretendard)만 jsDelivr CDN에서 불러옵니다. 담당: 박정민(화면)·김호아(배포).

교회 기본 정보(이름·주소·예배 시간·연락처·앱 주소·지도 링크)의 단일 진실은 [`content/교회-기본정보.md`](../content/교회-기본정보.md)입니다. 값을 바꿀 때는 그 파일을 먼저 고치고 이 페이지에 반영합니다.

## 로컬 확인
`index.html`을 브라우저로 열면 됩니다. 빌드 단계가 없습니다. 다크모드는 OS 설정(`prefers-color-scheme`)을 따릅니다.

## 페이지 구성 (위에서 아래)
1. 상단 바: 교회명 + "교회 앱 열기"
2. 히어로: 환영 문구 + 버튼 2개("처음 오셨나요" / "예배 시간 보기")
3. 큰 아이콘 바로가기 4개: 예배 안내 · 오시는 길 · 새가족 안내 · 10년의 기록(앱)
4. 예배 안내 표 5. 오시는 길 6. 새가족 3단계 7. 10주년 티저 8. 푸터
- 모바일(600px 이하)에서는 하단 고정 바(예배 시간·오시는 길·앱 열기)가 나타납니다(안산동산교회 퀵메뉴 방식).

벤치마크 반영: 만남의교회·안산동산(사람 중심 밝은 첫 화면, 지금은 사진 대신 따뜻한 그림), 온누리(환영 우선), 삼일교회(큰 아이콘 바로가기·시니어 가독성), 안산동산(하단 퀵 버튼). 피한 것: 어두운 영상 히어로, 영문 메뉴, 캡션 없는 그리드. 근거는 `docs/benchmark-교회홈페이지.md` 2·5장.

## 디자인 토큰
`<style>`의 `:root`에 CSS 변수로 정의합니다. 다크모드 값은 `@media (prefers-color-scheme:dark)` 블록에서 같은 이름으로 덮어씁니다.

| 토큰 | 라이트 | 다크 | 용도 |
|---|---|---|---|
| `--primary` | `#556b2f` 올리브 | `#b9c77f` | 주색: 주요 버튼, 링크, 아이콘 |
| `--primary-soft` | `#eef0e1` | `#2c3020` | 아이콘 원 배경, 층 표시 |
| `--accent` | `#9e4824` 테라코타 | `#e8a07a` | 보조색: "처음 오셨나요" 버튼, "확인 중" 표시 |
| `--accent-soft` | `#f8e6dc` | `#3a2a22` | "확인 중" 배경, 작은 머리표 |
| `--bg` / `--surface` | `#fbf8f3` / `#ffffff` | `#1c1a16` / `#26231e` | 페이지 / 카드 배경 |
| `--ink` / `--muted` | `#2b2721` / `#5e574d` | `#f3eee6` / `#cbc2b4` | 본문 / 보조 글자 |
| `--line` | `#e6dfd3` | `#3a352d` | 구분선 |
| `--hero-a/b/c` | 따뜻한 베이지 그라데이션 | 어두운 갈색 계열 | 히어로 배경 |
| `--hero-photo` | `none` | (같음) | 히어로 사진 교체 지점 |

- 글꼴: Pretendard → Apple SD Gothic Neo → 맑은 고딕 → Noto Sans KR → system-ui
- 본문 18px, 행간 1.7, 최대폭 1100px. 버튼 높이 48~56px(손가락 크기 44px 이상)
- 반응형: 데스크톱 4열 바로가기 / 태블릿(900px 이하) 2열 / 모바일(600px 이하) 1열 본문
- 대비: 본문·보조 글자·버튼 글자 모두 WCAG AA(4.5:1) 이상

## 사진 교체 방법
지금 히어로는 사진 없이 그라데이션 + 인라인 SVG(빛줄기·아치 창문·올리브 가지)입니다. 성도 사진이 준비되면(초상권 동의, EXIF/GPS 제거 필수, 벤치마크 5.3):
- 방법 A(간단): `landing/hero.jpg`를 두고 `:root`의 `--hero-photo`를 `linear-gradient(rgba(251,248,243,.2),rgba(251,248,243,.88)), url("hero.jpg")`로 바꿉니다. 그라데이션 덧씌우기로 글자 대비를 유지합니다. 다크모드 블록에도 어두운 덧씌우기로 같은 값을 넣습니다.
- 방법 B(반응형 사진): `index.html` 히어로 위 주석의 `<picture>` 코드로 `svg.hero-art`를 바꿉니다.
- CSP의 `img-src 'self'`라 사진은 `landing/` 안에 둡니다(외부 이미지 URL 불가).

## 확인 중 항목 (교체 목록)
| 위치 | 현재 값 | 교체할 내용 |
|---|---|---|
| 예배 안내 표 (4개 예배) | 확인 중 | 실제 예배 이름·시간·장소 |
| 오시는 길 대중교통 / 주차 | 확인 중 | 가까운 정류장·노선, 주차 가능 여부 |
| 푸터 전화·이메일 | 확인 중 | 대표 전화·이메일 |
| 푸터 개인정보처리방침 | `#privacy` (준비 중) | 실제 방침 페이지 링크 |
| `og.png` | 교회명+10주년 임시 이미지(1200x630, Pillow 생성) | 디자인 확정 후 같은 이름·크기로 교체. 카카오톡은 캐시가 있어 교체 뒤 카카오 디버거에서 갱신 |
| 히어로 | SVG 그림 | 성도 사진(위 "사진 교체 방법") |

확정된 값: 교회명, 주소(경기 안산시 단원구 광덕동로 99 6층), 앱 주소(`https://church-app.makingax.com`), 지도 링크(네이버·카카오, 도로명 주소 검색). 교단 표기는 넣지 않습니다.

## 배포 (Cloudflare Pages, 루트 도메인)
1. Cloudflare Pages에 프로젝트를 만든다(예: `church-landing`). 빌드 명령 없음, 출력 디렉터리 `landing`.
2. 변경은 PR로 `main`에 병합한 뒤 배포한다: `npx wrangler pages deploy landing --project-name church-landing --branch=main` (다른 브랜치는 미리보기 배포).
3. Pages 프로젝트의 Custom domain에 루트 도메인을 연결한다(DNS는 Cloudflare 프록시).
4. `_headers`(보안 헤더)가 응답에 적용되는지 확인한다: `curl -I https://<도메인>/`.

CSP는 `default-src 'none'`에 인라인 스타일과 jsDelivr(Pretendard CSS·글꼴 파일, `style-src`·`font-src`)만 허용합니다. 스크립트·외부 이미지·iframe을 추가하려면 `_headers`의 CSP도 함께 고칩니다.

## 품질 개선 (공유·접근성·메타)
- 공유 미리보기: `og:*`(title·description·type·url·locale·image 절대 URL·크기·alt), `twitter:card=summary_large_image`, `canonical`. 이미지는 `og.png`(PNG, 카카오는 SVG 미지원). `apple-touch-icon.png` 추가.
- 접근성: 본문 바로가기(포커스 시 표시)·`main` 포커스 이동, 링크·버튼 포커스 링, `prefers-reduced-motion`에서 애니메이션·전환 제거. 주요 글자·버튼 조합 대비를 계산해 라이트·다크 모두 AA(4.5:1) 이상 확인.
- `theme-color`는 라이트/다크 각각, `color-scheme` 선언. `404.html`(같은 톤, 홈 링크, noindex)은 Cloudflare Pages가 자동 사용.
- `_headers`: Permissions-Policy 확장, COOP, HSTS 추가, og 이미지 캐시. CSP는 그대로(`img-src 'self'`로 같은 도메인 이미지 허용, og 이미지는 크롤러가 받으므로 CSP와 무관).
- 모바일 390px 스크린샷으로 가로 스크롤·겹침 없음 확인.

공인 IP·DDNS·개인 계정명은 넣지 않습니다.
