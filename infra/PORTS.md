# 주의나라교회 포트 레지스트리 (단일 진실 공급원, SSOT)

포트 할당을 바꾸거나 새 포트를 쓰려면 **먼저 이 문서를 갱신**하고 그 다음 코드·compose를 고친다. 근거: PRD 10.2, security 문서 2장.

## 이 프로젝트의 포트

| 포트 | 바인드 | 용도 | 소유 |
|---|---|---|---|
| 8900 | 127.0.0.1 | FastAPI API (Cloudflare Tunnel 대상) | server (uvicorn, launchd 예정) |
| 5434 | 127.0.0.1 | PostgreSQL (컨테이너 내부 5432) | `infra/docker-compose.yml` postgres |
| 6381 | 127.0.0.1 | Redis (컨테이너 내부 6379) | `infra/docker-compose.yml` redis |
| 3901 | 127.0.0.1 | Uptime Kuma (컨테이너 내부 3001) | `infra/docker-compose.yml` uptime-kuma |
| 3900 | 127.0.0.1 | Flutter 웹 개발 서버(로컬) | app |
| 11434 | 127.0.0.1 | Ollama (Mac mini 로컬, 세바스찬 공용) | 외부 프로세스 |

## 금지: 세바스찬 점유 포트

같은 Mac mini에서 세바스찬이 쓰므로 **절대 사용하지 않는다**.

| 포트 | 세바스찬 용도 |
|---|---|
| 8800 | API |
| 5433 | PostgreSQL |
| 6380 | Redis |

## 규칙

- 전 포트 `127.0.0.1` 바인드. compose는 `127.0.0.1:호스트:컨테이너` 형식.
- 외부 노출은 **Cloudflare Tunnel만**. 공유기 포트포워딩 없음.
- Uptime Kuma(`status.<도메인>`)를 터널로 노출하려면 Cloudflare Access로 보호한다.
- 컨테이너 내부 포트(5432·6379·3001)는 호스트에 직접 노출하지 않는다.
