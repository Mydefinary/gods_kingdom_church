from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict

# 기본값은 전부 로컬 개발용이다. 시크릿(키·비밀번호·토큰)은 코드에 넣지 않고 환경변수/.env로만 주입한다.
# 포트는 같은 Mac mini의 세바스찬(8800/5433/6380)과 충돌하지 않게 8900/5434/6381을 쓴다
# (정본: infra/PORTS.md, PRD 10.2).

DEFAULT_JWT_SECRET = "dev-secret-change-me"


class Settings(BaseSettings):
    # server/ 에서 실행해도 레포 루트의 .env를 찾도록 둘 다 탐색 (뒤쪽 = server/.env가 우선).
    # 같은 키를 양쪽에 두지 말 것.
    model_config = SettingsConfigDict(
        env_file=("../.env", ".env"), env_file_encoding="utf-8", extra="ignore"
    )

    app_title: str = "주의나라교회 API"

    # PostgreSQL 16 + pgvector (호스트 5434 → 컨테이너 5432). 비밀번호는 .env의 DATABASE_URL로.
    database_url: str = "postgresql+asyncpg://church:church@127.0.0.1:5434/church"
    redis_url: str = "redis://127.0.0.1:6381/0"

    jwt_secret: str = DEFAULT_JWT_SECRET
    access_token_minutes: int = 15
    refresh_token_days: int = 30

    # ===== CORS =====
    # 쉼표 구분 허용 출처. 운영에서는 Flutter 웹 도메인(app.<도메인>)을 넣는다.
    # 기본은 로컬 개발 포트(Flutter 웹 개발 서버 3900, API 8900).
    cors_allow_origins: str = (
        "http://localhost:3900,http://127.0.0.1:3900,http://localhost:8900,http://127.0.0.1:8900"
    )
    # 추가 정규식(선택). 비우면 미사용. 예: http://(localhost|127\.0\.0\.1)(:\d+)?
    cors_allow_origin_regex: str = ""

    # ===== 로그인 브루트포스 방어 — Redis 고정 윈도우(1분) 카운터 =====
    # 0이면 해당 축 비활성. Redis 접근 실패 시 fail-open(로그인 허용).
    login_rate_per_email_min: int = 5
    login_rate_per_ip_min: int = 20
    refresh_rate_per_ip_min: int = 60

    # ===== 웹 refresh 토큰 HttpOnly 쿠키 (XSS 방어) =====
    refresh_cookie_name: str = "church_rt"
    # 웹과 API가 서브도메인 관계면 상위 도메인(.<도메인>)으로 공유. 비우면 host-only.
    refresh_cookie_domain: str = ""
    refresh_cookie_path: str = "/api/v1/auth"
    refresh_cookie_secure: bool = True

    # ===== 가입 승인 큐(초대코드 게이트 대체) =====
    # 소셜/이메일 첫 로그인 = 가입(pending). 승인 전에는 방문자 권한.
    # 아래 이메일로 가입한 계정은 자동 승인 + sysadmin 역할(최초 관리자 부트스트랩용, 쉼표 구분).
    bootstrap_sysadmin_emails: str = ""

    # ===== LLM 제공자 추상화 (ADR 0001: Ollama 기본 + Claude API 폴백) =====
    # 기본 제공자: ollama(로컬 Gemma) | anthropic(Claude API)
    llm_default_provider: str = "ollama"
    # 강제 제공자("" | ollama | anthropic). 설정되면 모든 LLM 호출이 이 제공자만 쓴다.
    llm_force_provider: str = ""
    # Ollama는 Anthropic 호환 /v1/messages를 네이티브로 제공한다(예: http://127.0.0.1:11434).
    # 비우면 ollama 제공자 비활성.
    ollama_base_url: str = ""
    ollama_api_key: str = ""
    ollama_model: str = "gemma4:12b"   # placeholder — Gemma 4 12B 실측(PRD Q3) 후 확정
    ollama_thinking: bool = False
    ollama_timeout_seconds: float = 300.0
    # Claude API(공식 anthropic SDK, Messages API). 키 미설정 시 anthropic 제공자 비활성.
    anthropic_api_key: str = ""
    anthropic_base_url: str = ""
    anthropic_model: str = "claude-opus-5-5"
    anthropic_model_light: str = "claude-haiku-5-5"
    # LLM API TLS 인증서 검증. 기본 True. 백신 TLS 검사 환경에서만 false.
    llm_verify_tls: bool = True
    llm_monthly_token_limit_default: int = 2_000_000

    # ===== 공개 교회 안내 챗봇 (POST /api/v1/ai-admin/chat, FR-AI-04 단순 버전) =====
    # 수치는 전부 가정값(초기 운영 후 조정). 한도 0이면 해당 축 비활성.
    chatbot_enabled: bool = True
    # 지식 파일 경로. 비우면 레포의 content/교회-기본정보.md. 상대 경로는 실행 디렉터리 기준.
    chatbot_knowledge_path: str = ""
    # Ollama 모델. 비우면 ollama_model.
    chatbot_model: str = ""
    chatbot_rate_per_ip_min: int = 5
    chatbot_rate_per_ip_day: int = 30
    chatbot_rate_global_day: int = 500
    chatbot_max_concurrency: int = 2          # 동시 LLM 호출 수(Mac mini 보호)
    chatbot_queue_wait_seconds: float = 5.0   # 빈 자리 대기 한도 → 초과 시 503 busy
    chatbot_timeout_seconds: float = 60.0     # LLM 호출 타임아웃 → 초과 시 503
    chatbot_max_output_tokens: int = 400
    # Claude API 폴백 허용(비용 발생). 기본 끔 — 공개 엔드포인트라 비용 통제.
    chatbot_allow_claude_fallback: bool = False

    # ===== RAG 임베딩 (bge-m3, 1024차원) =====
    # base_url 미설정이면 임베딩 비활성(색인·검색 스킵).
    embedding_provider: str = "ollama"        # ollama | openai
    embedding_base_url: str = ""
    embedding_model: str = "bge-m3"
    embedding_dim: int = 1024
    embedding_api_key: str = ""
    embedding_fallback: str = ""

    # ===== 서비스용 파일 스토리지 (정본) — NAS는 미러 사본 =====
    storage_backend: str = "local"          # "local" | "s3" (S3 호환: R2 등, PRD Q13)
    storage_local_path: str = "./storage"
    storage_s3_bucket: str = ""
    storage_s3_endpoint: str = ""
    storage_s3_access_key: str = ""
    storage_s3_secret_key: str = ""
    storage_s3_region: str = "auto"
    # 메신저 첨부 사용자별 저장 한도(MB). 0이면 무제한. (세바스찬의 요금제별 한도를 단일 값으로 대체)
    attachment_quota_mb_per_user: int = 1024

    # ===== NAS 미러링(역방향, FR-EVT-03) — 워커가 큐에서 꺼내 NAS로 복사 =====
    # 비우면 미러링 비활성(작업은 큐에 쌓이기만 한다). 서버→NAS 접근 방식은 PRD Q13.
    nas_mirror_root: str = ""
    mirror_stream: str = "mirror:jobs"

    # Cloudflare Turnstile(봇 방지) 시크릿. 미설정 시 검증 스킵.
    turnstile_secret: str = ""

    # ===== 소셜 로그인 =====
    google_oauth_client_ids: str = ""   # 쉼표 구분(web/iOS/Android). 비우면 503.
    apple_oauth_client_ids: str = ""    # iOS 번들 ID + 웹 Service ID. 비우면 503.
    kakao_app_id: str = ""              # 카카오 앱 숫자 id. 비우면 503.

    # FCM 서비스 계정 JSON 경로. 미설정 시 푸시 no-op. (파일은 저장소에 두지 않는다)
    fcm_credentials_file: str = ""

    bot_email: str = "bot@church.local"
    bot_nickname: str = "주의나라 도우미"

    # ===== 이메일 (Resend) — 보조 가입 경로용. 미설정 시 발송 no-op =====
    resend_api_key: str = ""
    email_from: str = "no-reply@example.org"
    email_from_name: str = "주의나라교회"
    site_url: str = "http://127.0.0.1:8900"
    site_name_ko: str = "주의나라교회"
    email_verification_ttl_hours: int = 24
    password_reset_ttl_hours: int = 2

    # ===== 워커 (Redis Stream) =====
    ai_jobs_stream: str = "ai:jobs"
    ai_jobs_group: str = "workers"
    worker_stale_ms: int = 300000
    worker_lease_ttl: int = 600
    worker_concurrency: int = 1   # 로컬 LLM(Ollama) 기준 1 권장

    # ===== DM 요청 스팸 가드 =====
    dm_guard_enabled: bool = True
    dm_guard_per_minute: int = 10
    dm_guard_per_hour: int = 60
    dm_guard_fanout_window_sec: int = 60
    dm_guard_fanout_distinct: int = 8

    def is_default_jwt_secret(self) -> bool:
        """JWT 시크릿이 기본 플레이스홀더 그대로인지(=미설정/로드 실패 의심)."""
        return self.jwt_secret == DEFAULT_JWT_SECRET

    def cors_origin_list(self) -> list[str]:
        return [c.strip() for c in self.cors_allow_origins.split(",") if c.strip()]

    def bootstrap_sysadmin_email_list(self) -> list[str]:
        return [
            e.strip().lower() for e in self.bootstrap_sysadmin_emails.split(",") if e.strip()
        ]

    def google_oauth_client_id_list(self) -> list[str]:
        return [c.strip() for c in self.google_oauth_client_ids.split(",") if c.strip()]

    def apple_oauth_client_id_list(self) -> list[str]:
        return [c.strip() for c in self.apple_oauth_client_ids.split(",") if c.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
