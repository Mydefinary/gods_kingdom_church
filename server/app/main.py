import logging
import os
from contextlib import asynccontextmanager

import redis.asyncio as aioredis
from fastapi import Depends, FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.attachments import router as attachments_router
from app.api.auth import me_router, router as auth_router
from app.api.blocks import blocks_router
from app.api.conversations import router as conversations_router
from app.api.deps import get_approved_user
from app.api.dm_requests import dm_requests_router
from app.api.feedback import router as feedback_router
from app.api.messages import router as messages_router
from app.api.quota import router as quota_router
from app.api.users import users_router
from app.config import get_settings
from app.db import SessionLocal, engine
from app.models import Base
from app.modules.ai_admin.router import router as ai_admin_router
from app.modules.assemblies.router import router as assemblies_router
from app.modules.audit.router import router as audit_router
from app.modules.bulletins.router import router as bulletins_router
from app.modules.cell_groups.router import router as cell_groups_router
from app.modules.church_events.router import router as church_events_router
from app.modules.members.router import router as members_router
from app.modules.members.service import ensure_roles
from app.modules.mirror.router import router as mirror_router
from app.modules.prayers.router import router as prayers_router
from app.services.bot import ensure_bot_user
from app.ws.fanout import ConnectionManager
from app.ws.gateway import router as ws_router

logging.basicConfig(level=logging.INFO)


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    # JWT 시크릿이 기본 플레이스홀더면 .env 로드 실패/미설정 의심 — 명확히 경고(중단은 안 함).
    if settings.is_default_jwt_secret():
        logging.critical("JWT 시크릿이 기본값입니다 — .env 로드 실패 또는 미설정. 토큰 위조 가능!")
    if not hasattr(app.state, "redis"):
        app.state.redis = aioredis.from_url(settings.redis_url, decode_responses=True)
    # 개발 편의: 스키마 미존재 시 생성. 운영은 DEV_CREATE_ALL=false + alembic upgrade head.
    if os.environ.get("DEV_CREATE_ALL", "true").lower() == "true":
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
    async with SessionLocal() as session:
        await ensure_roles(session)
        await ensure_bot_user(session, settings)
    manager = ConnectionManager(app.state.redis)
    app.state.manager = manager
    await manager.start()
    yield
    await manager.stop()
    await app.state.redis.aclose()


app = FastAPI(title=get_settings().app_title, lifespan=lifespan)

# CORS: 허용 출처는 환경변수(CORS_ALLOW_ORIGINS, 쉼표 구분)로만 정한다.
# 웹 refresh 토큰을 HttpOnly 쿠키로 주고받으므로 allow_credentials=True → 와일드카드 금지.
_settings = get_settings()
app.add_middleware(
    CORSMiddleware,
    allow_origins=_settings.cors_origin_list(),
    allow_origin_regex=_settings.cors_allow_origin_regex or None,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    # 다른 출처의 Flutter 웹이 429의 대기 시간을 읽을 수 있게 노출(CORS 기본 비노출 헤더).
    expose_headers=["Retry-After"],
)

# 코어(세바스찬 승계) — 전부 /api/v1
# 인증·내 정보는 승인 전에도 열려 있다(승인 대기 안내 화면용).
app.include_router(auth_router, prefix="/api/v1")
app.include_router(me_router, prefix="/api/v1")
# 메신저·사용자 검색·첨부·AI 사용량은 승인 교인 전용(PRD 5.6·5.7, 서버가 최종 판단).
_approved = [Depends(get_approved_user)]
for r in (
    users_router,
    dm_requests_router,
    blocks_router,
    conversations_router,
    messages_router,
    attachments_router,
    quota_router,
    feedback_router,
):
    app.include_router(r, prefix="/api/v1", dependencies=_approved)

# 교회 도메인 모듈 — 라우터 자체 prefix가 /api/v1/<모듈>
for r in (
    members_router,
    bulletins_router,
    church_events_router,
    prayers_router,
    cell_groups_router,
    assemblies_router,
    mirror_router,
    ai_admin_router,
    audit_router,
):
    app.include_router(r)

app.include_router(ws_router)


@app.get("/healthz")
async def healthz():
    return {"ok": True}


@app.get("/api/v1/health")
async def health():
    """관리자 상태 화면·Uptime Kuma용 가벼운 생존 확인(FR-ADM-07). DB·Redis 점검은 TODO."""
    return {"ok": True, "service": "church-server"}
