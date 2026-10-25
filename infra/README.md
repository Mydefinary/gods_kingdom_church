# infra — 로컬 인프라

PostgreSQL 16(pgvector)·Redis·Uptime Kuma를 Docker compose로 띄웁니다(프로젝트 이름 `church`). 포트는 [PORTS.md](PORTS.md)가 정본이며 전부 127.0.0.1 바인드입니다.

## 기동 순서

```bash
cd infra
cp .env.example .env          # POSTGRES_PASSWORD 등을 실제 값으로 수정 (.env 는 git 제외)
docker compose --env-file .env up -d
docker compose --env-file .env ps   # postgres·redis 가 healthy 인지 확인
```

헬스 확인:

```bash
docker compose --env-file .env exec postgres pg_isready -U church -d church
docker compose --env-file .env exec redis redis-cli ping      # PONG
# Uptime Kuma: 브라우저에서 http://127.0.0.1:3901 (최초 접속 시 관리자 계정 생성)
```

Cloudflare Tunnel(선택, 프로파일 `tunnel`): `.env`에 `TUNNEL_TOKEN`을 채우고 `docker compose --env-file .env --profile tunnel up -d`. 호스트명 라우팅 구조는 `cloudflared/config.yml.example` 참고. 컨테이너에서 호스트 API로 가려면 서비스 URL을 `http://host.docker.internal:8900`으로 지정합니다.

설정 검증: `docker compose -f docker-compose.yml --env-file .env.example config`

## Mac mini 상시화

Docker 자동 시작을 믿지 않고 launchd로 API·워커·compose를 상시화합니다. 세바스찬 `C:\개발\세바스찬\infra\autostart\mac`을 참조해 포크합니다(포트·라벨은 이 프로젝트 값으로 변경).

## 구성

| 경로 | 내용 |
|---|---|
| `docker-compose.yml` | postgres, redis, uptime-kuma, (tunnel) cloudflared |
| `PORTS.md` | 포트 SSOT |
| `.env.example` | 환경변수 견본 |
| `cloudflared/` | 터널 ingress 예시 (`config.yml`은 git 제외) |
| `backup/` | DB 백업 설계 |
