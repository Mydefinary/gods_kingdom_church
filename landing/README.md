# landing — 정적 랜딩 1페이지

루트 도메인용 순수 HTML + 인라인 CSS 1페이지입니다(ADR 0002). 외부 JS·서버·API 호출이 없습니다. 담당: 박정민(화면)·김호아(배포).

## 로컬 확인
`index.html`을 브라우저로 열면 됩니다. 빌드 단계가 없습니다.

## 배포 (Cloudflare Pages, 루트 도메인)
1. Cloudflare Pages에 프로젝트를 만든다(예: `church-landing`). 빌드 명령 없음, 출력 디렉터리 `landing`.
2. 변경은 PR로 `main`에 병합한 뒤 배포한다: `npx wrangler pages deploy landing --project-name church-landing --branch=main` (다른 브랜치는 미리보기 배포).
3. Pages 프로젝트의 Custom domain에 루트 도메인을 연결한다(DNS는 Cloudflare 프록시).
4. `_headers`(보안 헤더)가 응답에 적용되는지 확인한다: `curl -I https://<도메인>/`.

CSP는 `default-src 'none'`에 인라인 스타일만 허용합니다. 스크립트·외부 이미지·iframe을 추가하려면 `_headers`의 CSP도 함께 고칩니다.

## placeholder 교체 목록
| 위치 | 현재 값 | 교체할 내용 |
|---|---|---|
| `<head>` og:title / description | 교회 이름·환영 문구 | 최종 문구 |
| `<head>` og:image | `https://example.church/og-image.jpg` | 1200x630 이미지(EXIF GPS 제거, 초상권 동의 필수)를 `landing/`에 두고 절대 URL |
| `<head>` og:url | `https://example.church/` | 실제 루트 도메인 |
| 버튼 "교회 앱 열기" (2곳) | `https://app.example.church` | 실제 `app.<도메인>` |
| 예배 시간 표 | 확인 필요 | 실제 예배 시간 |
| 오시는 길 주소 | `[교회 주소 확인 필요]` | 실제 주소 |
| 네이버/카카오 지도 링크 | 지도 첫 화면 | 교회 위치 공유 링크 |
| 푸터 연락처 | `[연락처 확인 필요]` | 대표 전화·이메일 |

공인 IP·DDNS·개인 계정명은 넣지 않습니다.
