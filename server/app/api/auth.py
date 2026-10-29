import datetime as dt
import logging
import time

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, EmailStr, Field
from sqlalchemy import delete, select

from app.api.deps import SessionDep, SettingsDep, UserDep, get_redis
from app.auth.jwt import (
    create_access_token,
    generate_url_token,
    hash_refresh_token,
    hash_url_token,
    new_refresh_token,
)
from app.auth.passwords import hash_password, verify_password
from app.models import (
    Conversation,
    ConversationMember,
    Device,
    EmailVerification,
    Message,
    PasswordReset,
    User,
    utcnow,
)
from app.services.bot import get_bot_user
from app.ws.fanout import notify_user_updated
from app.services.email import send_password_reset_email, send_verification_email
from app.modules.members.service import get_user_roles, maybe_bootstrap_sysadmin

log = logging.getLogger(__name__)

router = APIRouter(prefix="/auth", tags=["auth"])

WELCOME_TEXT = (
    "안녕하세요, 주의나라교회 도우미예요. 교회 생활에 궁금한 점을 편하게 물어보세요. "
    "가입 승인 후에는 기도·조 모임·공동의회 자료 같은 교인 기능을 이용할 수 있어요."
)


# ---------- 로그인 브루트포스 방어(BL-63) ----------
# Redis 고정 윈도우(1분) 카운터. Cloudflare 터널 뒤라 CF-Connecting-IP 우선.
# Redis 실패 시 fail-open(로그인 허용 + warning) — 가용성 우선. 임계는 config에서.
_RATE_LIMIT_MSG = "로그인 시도가 너무 많습니다. 잠시 후 다시 시도해 주세요."


def _client_ip(request: Request) -> str:
    """Cloudflare 터널 뒤 실제 클라이언트 IP. CF-Connecting-IP 우선, 없으면 소켓 주소."""
    cf = request.headers.get("CF-Connecting-IP")
    if cf and cf.strip():
        return cf.strip()
    return request.client.host if request.client else "unknown"


async def _enforce_rate_limit(
    redis,
    bucket: str,
    ident: str,
    limit: int,
    *,
    window_sec: int = 60,
    detail: str | None = None,
) -> None:
    """고정 윈도우 카운터로 bucket:ident 시도를 제한. 초과 시 429.

    limit<=0이면 비활성(그대로 통과). Redis 접근 실패는 fail-open(허용 + warning) —
    레이트리밋 때문에 로그인이 죽으면 안 된다.

    `window_sec`은 윈도우 길이(기본 60초 — 로그인·refresh 축의 기존 동작).
    윈도우 길이를 바꿔 다른 레이트리밋에도 재사용할 수 있다.
    `detail`은 429 응답 문구(미지정 시 로그인용 기본 문구).
    """
    if limit <= 0 or redis is None:
        return
    window_sec = max(1, int(window_sec))
    window = int(time.time() // window_sec)
    key = f"authrl:{bucket}:{ident}:{window}"
    try:
        count = await redis.incr(key)
        await redis.expire(key, window_sec + 5)
    except Exception:
        log.warning("auth rate-limit redis 접근 실패 — fail-open (bucket=%s)", bucket)
        return
    if int(count) > limit:
        raise HTTPException(status_code=429, detail=detail or _RATE_LIMIT_MSG)


# ---------- BL-47: 웹 refresh 토큰 HttpOnly 쿠키 ----------
#
# 웹은 refresh 토큰을 JS가 못 읽는 HttpOnly 쿠키로 받아 XSS 탈취를 막는다. 클라이언트가
# use_cookie=true(body 또는 X-Use-Cookie 헤더)로 옵트인할 때만 쿠키 방식이 되고, 그 경우
# 응답 body에는 refresh_token을 넣지 않는다. 모바일은 옵트인하지 않으므로 기존 body 방식 유지.


def _wants_cookie(flag: bool, request: Request) -> bool:
    """클라이언트가 쿠키 방식을 원하는지 — body use_cookie 우선, 없으면 X-Use-Cookie 헤더."""
    if flag:
        return True
    hv = (request.headers.get("X-Use-Cookie") or "").strip().lower()
    return hv in ("1", "true", "yes")


def _set_refresh_cookie(response: Response, settings, token: str) -> None:
    """refresh 토큰을 HttpOnly 쿠키로 발급. 도메인은 설정값(비면 host-only)."""
    response.set_cookie(
        key=settings.refresh_cookie_name,
        value=token,
        max_age=settings.refresh_token_days * 24 * 3600,
        path=settings.refresh_cookie_path,
        domain=settings.refresh_cookie_domain or None,
        secure=settings.refresh_cookie_secure,
        httponly=True,
        samesite="none",
    )


def _clear_refresh_cookie(response: Response, settings) -> None:
    """refresh 쿠키 삭제(Max-Age=0). 발급 시와 동일 속성으로 맞춰 브라우저가 확실히 지우게."""
    response.set_cookie(
        key=settings.refresh_cookie_name,
        value="",
        max_age=0,
        path=settings.refresh_cookie_path,
        domain=settings.refresh_cookie_domain or None,
        secure=settings.refresh_cookie_secure,
        httponly=True,
        samesite="none",
    )


def _deliver_refresh(
    request: Request, response: Response, settings, result: dict, refresh: str, use_cookie_flag: bool
) -> dict:
    """refresh 토큰을 방식에 맞게 전달 — 쿠키 방식이면 Set-Cookie, 아니면 body에 담는다."""
    if _wants_cookie(use_cookie_flag, request):
        _set_refresh_cookie(response, settings, refresh)
    else:
        result["refresh_token"] = refresh
    return result


class DeviceIn(BaseModel):
    platform: str = "unknown"
    fcm_token: str | None = None


class RegisterIn(BaseModel):
    """이메일+비밀번호 가입 요청(소셜 로그인 키 발급 전 기본 가입 경로).

    - `nickname`은 **교회에서 부르는 이름(표시 이름)** 이다. 승인 시 교인(members.name)을
      새로 만들면 이 값이 기본 이름이 된다. 필드명은 세바스찬·앱 API 호환을 위해 유지한다.
    - 가입 직후 계정은 approval_status=pending(방문자 권한)이고, 이메일 미인증이어도
      로그인은 된다(승인 여부가 권한을 가른다 — 아래 login 참고).
    """

    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    # 교회에서 부르는 이름(표시 이름). 필드명은 API 호환용.
    nickname: str = Field(min_length=1, max_length=50)
    # 가입 시 선택한 IANA 타임존(예: Asia/Seoul). 미지정 시 모델 기본값(Asia/Seoul).
    timezone: str | None = Field(default=None, max_length=40)
    # Cloudflare Turnstile 토큰(봇 방지). secret 미설정 시 서버에서 검증 스킵.
    turnstile_token: str | None = None


def _validate_timezone(tz: str) -> None:
    """유효한 IANA 타임존이 아니면 422. (예: Asia/Seoul)"""
    from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

    try:
        ZoneInfo(tz)
    except (ZoneInfoNotFoundError, ValueError):
        raise HTTPException(status_code=422, detail="invalid timezone")


class LoginIn(BaseModel):
    email: EmailStr
    password: str
    device: DeviceIn = DeviceIn()
    # BL-47: true면 refresh 토큰을 body 대신 HttpOnly 쿠키로 받는다(웹 XSS 방어).
    use_cookie: bool = False


class RefreshIn(BaseModel):
    # BL-47: 쿠키 방식(웹)은 body에 토큰이 없고 쿠키에서 읽는다 → optional.
    refresh_token: str | None = None
    use_cookie: bool = False


def _user_out(user: User) -> dict:
    return {
        "id": user.id,
        "email": user.email,
        "nickname": user.nickname,
        "bio": user.bio,
        "timezone": user.timezone,
        # 가입 승인 상태(pending/approved/rejected)와 연결된 교인 id(PRD FR-AUTH-02).
        "approval_status": user.approval_status,
        "member_id": user.member_id,
        "avatar_url": f"/users/{user.id}/photo" if user.avatar_path else None,
        "avatar_original_url": (
            f"/users/{user.id}/photo/original" if user.avatar_original_path else None
        ),
        "email_verified": user.email_verified,
        "allow_all_dm": user.allow_all_dm,
    }


def _issue_verification(session, settings, user: User) -> str:
    """인증 토큰을 발급하고 (DB에 해시 저장) 원문 토큰을 반환. commit은 호출자 책임."""
    raw, hashed = generate_url_token()
    ver = EmailVerification(
        user_id=user.id,
        token_hash=hashed,
        expires_at=utcnow() + dt.timedelta(hours=settings.email_verification_ttl_hours),
    )
    session.add(ver)
    return raw


def _verify_url(settings, raw: str) -> str:
    return f"{settings.site_url}/api/v1/auth/verify?token={raw}"


def _result_html(title: str, message: str, ok: bool) -> str:
    color = "#16a34a" if ok else "#dc2626"
    return f"""<!DOCTYPE html>
<html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title></head>
<body style="font-family:-apple-system,'Apple SD Gothic Neo',system-ui,sans-serif;
 line-height:1.6;color:#1f2937;max-width:480px;margin:60px auto;padding:24px;text-align:center;">
  <h2 style="color:{color};margin-bottom:12px;">{title}</h2>
  <p>{message}</p>
</body></html>"""


async def _provision_new_user(session, settings, user: User) -> Conversation:
    """신규 사용자 공통 사이드이펙트: 최초 관리자 부트스트랩 + 봇 DM 생성 + 환영 메시지.

    register / 소셜 신규가입이 공유한다(동작 일관성). commit은 호출자 책임.
    신규 계정은 approval_status=pending(방문자 권한)으로 시작한다. 단 BOOTSTRAP_SYSADMIN_EMAILS에
    등록된 이메일이면 자동 승인 + sysadmin 역할(첫 관리자가 승인 큐를 처리할 수 있게).
    """
    await maybe_bootstrap_sysadmin(session, settings, user)

    # 가입 즉시 봇 DM 생성 + 환영 메시지
    bot = await get_bot_user(session, settings)
    conv = Conversation(type="bot_dm", title=settings.bot_nickname)
    session.add(conv)
    await session.flush()
    session.add_all(
        [
            ConversationMember(conversation_id=conv.id, user_id=user.id, role="owner"),
            ConversationMember(conversation_id=conv.id, user_id=bot.id),
            Message(conversation_id=conv.id, sender_id=bot.id, content={"type": "text", "text": WELCOME_TEXT}),
        ]
    )

    return conv


@router.post("/register", status_code=201)
async def register(body: RegisterIn, session: SessionDep, settings: SettingsDep):
    from app.services.turnstile import verify_turnstile

    if not await verify_turnstile(settings, body.turnstile_token):
        raise HTTPException(status_code=403, detail="bot verification failed")
    dup = (await session.execute(select(User).where(User.email == body.email))).scalars().first()
    if dup is not None:
        raise HTTPException(status_code=409, detail="email already registered")

    if body.timezone is not None:
        _validate_timezone(body.timezone)

    user = User(email=body.email, password_hash=hash_password(body.password), nickname=body.nickname)
    if body.timezone is not None:
        user.timezone = body.timezone
    session.add(user)
    await session.flush()

    conv = await _provision_new_user(session, settings, user)

    # 이메일 인증 토큰 발급 + 발송
    raw = _issue_verification(session, settings, user)
    await session.commit()

    sent = send_verification_email(
        user.email, user.nickname, _verify_url(settings, raw), settings
    )
    # 데이터 최소화: 로그에는 계정 id와 메일 발송 여부만 남긴다(이메일·이름은 남기지 않음).
    log.info("register user_id=%s mail_sent=%s", user.id, sent)
    return {"user": _user_out(user), "bot_conversation_id": conv.id}


# ---------- 이메일 인증 ----------


@router.get("/verify", response_class=HTMLResponse)
async def verify_email(token: str, session: SessionDep):
    """이메일 인증 링크 진입점 (웹 브라우저에서 열림). 결과를 HTML로 안내."""
    token_hash = hash_url_token(token)
    ver = (
        await session.execute(
            select(EmailVerification).where(EmailVerification.token_hash == token_hash)
        )
    ).scalars().first()

    if ver is None:
        return HTMLResponse(
            _result_html("인증 실패", "유효하지 않은 인증 링크입니다.", ok=False),
            status_code=400,
        )
    if ver.used_at is not None:
        return HTMLResponse(
            _result_html("이미 인증됨", "이미 사용된 인증 링크입니다. 바로 로그인하세요.", ok=True),
            status_code=200,
        )
    if ver.expires_at.replace(tzinfo=dt.timezone.utc) < utcnow():
        return HTMLResponse(
            _result_html(
                "링크 만료",
                "인증 링크가 만료됐습니다. 앱에서 인증 메일을 다시 받아주세요.",
                ok=False,
            ),
            status_code=400,
        )

    user = await session.get(User, ver.user_id)
    if user is None:
        return HTMLResponse(
            _result_html("인증 실패", "사용자를 찾을 수 없습니다.", ok=False),
            status_code=400,
        )

    user.email_verified = True
    ver.used_at = utcnow()
    await session.commit()
    log.info("email_verified user_id=%s", user.id)
    return HTMLResponse(
        _result_html("이메일 인증 완료", "이메일 인증이 완료됐습니다. 이제 앱을 이용하세요.", ok=True),
        status_code=200,
    )


class ResendIn(BaseModel):
    email: EmailStr


@router.post("/resend-verification")
async def resend_verification(body: ResendIn, session: SessionDep, settings: SettingsDep):
    """인증 메일 재발송. 이메일 enumeration 방지를 위해 결과 메시지는 항상 동일."""
    user = (
        await session.execute(select(User).where(User.email == body.email))
    ).scalars().first()
    generic = {"message": "가입 이력이 있고 미인증 상태라면 인증 메일을 다시 보냈습니다."}

    if user is None or user.is_bot or user.email_verified:
        return generic

    raw = _issue_verification(session, settings, user)
    await session.commit()
    send_verification_email(user.email, user.nickname, _verify_url(settings, raw), settings)
    return generic


# ---------- 비밀번호 재설정 ----------
#
# 서버는 비밀번호를 argon2 해시로만 저장 → 평문 복원 불가하므로 "알려주기"는 불가.
# 대신 이메일로 재설정 링크를 보낸다. 아이디는 곧 이메일(로그인 식별자)이므로
# 별도 "아이디 찾기"는 없고, 안내 문구로 "이메일이 로그인 아이디"임을 알린다.


class ForgotPasswordIn(BaseModel):
    email: EmailStr
    turnstile_token: str | None = None


class ResetPasswordIn(BaseModel):
    token: str = Field(min_length=1)
    new_password: str = Field(min_length=8, max_length=128)


def _reset_url(settings, raw: str) -> str:
    """메일 링크 — 프런트엔드(앱/웹) 라우트로 연결. 웹에서 열면 새 비번 입력 화면."""
    return f"{settings.site_url}/auth/reset-password?token={raw}"


@router.post("/forgot-password")
async def forgot_password(body: ForgotPasswordIn, session: SessionDep, settings: SettingsDep):
    """비밀번호 재설정 메일 발송. enumeration 방지를 위해 결과 메시지는 항상 동일."""
    from app.services.turnstile import verify_turnstile

    if not await verify_turnstile(settings, body.turnstile_token):
        raise HTTPException(status_code=403, detail="bot verification failed")
    generic = {
        "message": "가입된 이메일이라면 비밀번호 재설정 링크를 보냈습니다. 메일함을 확인해주세요."
    }
    user = (
        await session.execute(select(User).where(User.email == body.email))
    ).scalars().first()

    # 존재 여부와 무관하게 동일 응답. 봇 계정(password_hash=None)은 재설정 대상 아님.
    if user is None or user.is_bot:
        return generic

    # 기존 미사용 토큰 정리(한 사용자당 살아있는 토큰은 1개만) — 재발급 시 이전 링크 무효화.
    await session.execute(
        delete(PasswordReset).where(
            PasswordReset.user_id == user.id, PasswordReset.used_at.is_(None)
        )
    )
    raw, hashed = generate_url_token()
    session.add(
        PasswordReset(
            user_id=user.id,
            token_hash=hashed,
            expires_at=utcnow() + dt.timedelta(hours=settings.password_reset_ttl_hours),
        )
    )
    await session.commit()
    sent = send_password_reset_email(user.email, user.nickname, _reset_url(settings, raw), settings)
    log.info("forgot_password user_id=%s mail_sent=%s", user.id, sent)
    return generic


@router.post("/reset-password")
async def reset_password(body: ResetPasswordIn, session: SessionDep):
    """재설정 토큰 검증 → 새 비밀번호 설정. 성공 시 기존 세션(리프레시 토큰) 전부 무효화."""
    token_hash = hash_url_token(body.token)
    pr = (
        await session.execute(
            select(PasswordReset).where(PasswordReset.token_hash == token_hash)
        )
    ).scalars().first()

    if pr is None or pr.used_at is not None:
        raise HTTPException(status_code=400, detail="invalid or used token")
    if pr.expires_at.replace(tzinfo=dt.timezone.utc) < utcnow():
        raise HTTPException(status_code=400, detail="token expired")

    user = await session.get(User, pr.user_id)
    if user is None or user.is_bot:
        raise HTTPException(status_code=400, detail="invalid token")

    user.password_hash = hash_password(body.new_password)
    pr.used_at = utcnow()
    # 보안: 비번 변경 시 모든 기기의 리프레시 토큰 무효화 → 탈취 세션 강제 로그아웃.
    await session.execute(
        delete(Device).where(Device.user_id == user.id)
    )
    await session.commit()
    log.info("password_reset_done user_id=%s", user.id)
    return {"message": "비밀번호가 변경됐습니다. 새 비밀번호로 로그인해주세요."}


@router.get("/reset-password", response_class=HTMLResponse)
async def reset_password_page(token: str, session: SessionDep):
    """메일 링크가 (앱이 아닌) API로 직접 열렸을 때의 폴백 — 토큰 유효성만 안내.

    정상 흐름은 프런트엔드 라우트(/auth/reset-password)가 이 화면을 대체한다.
    여기서는 서버 렌더 HTML로 토큰 상태만 알려주고 앱/웹으로 유도한다.
    """
    token_hash = hash_url_token(token)
    pr = (
        await session.execute(
            select(PasswordReset).where(PasswordReset.token_hash == token_hash)
        )
    ).scalars().first()

    if pr is None or pr.used_at is not None:
        return HTMLResponse(
            _result_html("링크 오류", "유효하지 않거나 이미 사용된 재설정 링크입니다.", ok=False),
            status_code=400,
        )
    if pr.expires_at.replace(tzinfo=dt.timezone.utc) < utcnow():
        return HTMLResponse(
            _result_html("링크 만료", "재설정 링크가 만료됐습니다. 다시 요청해주세요.", ok=False),
            status_code=400,
        )
    return HTMLResponse(
        _result_html(
            "비밀번호 재설정",
            "주의나라교회 앱(또는 웹)에서 이 링크를 열어 새 비밀번호를 설정해주세요.",
            ok=True,
        ),
        status_code=200,
    )


@router.post("/login")
async def login(
    body: LoginIn,
    request: Request,
    response: Response,
    session: SessionDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    # BL-63: 브루트포스 방어 — IP별 + 이메일별 상한(전체 시도 카운트). 자격증명 검증 전에
    # 적용해 무차별 대입을 조기 차단. Redis 실패 시 fail-open.
    ip = _client_ip(request)
    await _enforce_rate_limit(redis, "login:ip", ip, settings.login_rate_per_ip_min)
    await _enforce_rate_limit(redis, "login:email", body.email.lower(), settings.login_rate_per_email_min)

    user = (await session.execute(select(User).where(User.email == body.email))).scalars().first()
    if user is None or user.is_bot or not verify_password(body.password, user.password_hash):
        raise HTTPException(status_code=401, detail="invalid credentials")
    # 결정: 이메일 미인증(email_verified=false)이어도 로그인은 막지 않는다. 권한은 가입 승인
    # (approval_status)이 가르며, 승인 전에는 방문자 권한이라 교인 기능 API가 403이다.
    # 데모처럼 메일(RESEND_API_KEY) 미설정 환경에서도 가입→승인 흐름이 끊기지 않게 하기 위함.

    device, refresh = _issue_session(session, settings, user, body.device)
    await session.commit()
    result = {
        "access_token": create_access_token(user.id, settings),
        "device_id": device.id,
        "user": _user_out(user),
    }
    return _deliver_refresh(request, response, settings, result, refresh, body.use_cookie)


class OAuthGoogleIn(BaseModel):
    id_token: str = Field(min_length=1)
    device: DeviceIn = DeviceIn()
    use_cookie: bool = False


def _issue_session(session, settings, user: User, device_in: DeviceIn) -> tuple[Device, str]:
    """로그인 세션 발급 — Device 생성 + refresh 토큰. (login과 동일 로직)"""
    refresh = new_refresh_token()
    device = Device(
        user_id=user.id,
        platform=device_in.platform,
        fcm_token=device_in.fcm_token,
        refresh_token_hash=hash_refresh_token(refresh),
    )
    session.add(device)
    return device, refresh


@router.post("/oauth/google")
async def oauth_google(
    body: OAuthGoogleIn, request: Request, response: Response,
    session: SessionDep, settings: SettingsDep,
):
    """Google ID 토큰으로 로그인/가입.

    매핑: ① (provider=google, sub) 일치 → 그 사용자 ② 같은 email 사용자 → 연결
    ③ 둘 다 없음 → 신규 생성. 모두 access/refresh 토큰 발급(login/register와 일관).

    신규 계정은 가입 승인 큐(pending)로 들어간다(초대코드 게이트 없음).
    """
    from app.services.oauth_google import GoogleTokenError, verify_google_id_token

    if not settings.google_oauth_client_id_list():
        raise HTTPException(status_code=503, detail="구글 로그인 미설정")

    try:
        claims = await verify_google_id_token(settings, body.id_token)
    except GoogleTokenError as e:
        log.info("oauth_google verify failed: %s", e)
        raise HTTPException(status_code=401, detail="invalid google token")

    sub = claims["sub"]
    email = claims["email"]
    name = claims.get("name") or email.split("@")[0]

    # ① (provider=google, sub) 일치 사용자
    user = (
        await session.execute(
            select(User).where(User.oauth_provider == "google", User.oauth_sub == sub)
        )
    ).scalars().first()

    conv = None
    if user is None:
        # ② 같은 email 사용자 있으면 연결
        user = (
            await session.execute(select(User).where(User.email == email))
        ).scalars().first()
        if user is not None:
            if user.is_bot:
                raise HTTPException(status_code=401, detail="invalid google token")
            user.oauth_provider = "google"
            user.oauth_sub = sub
            user.email_verified = True
        else:
            # ③ 신규 생성 — approval_status=pending(관리자 승인 대기)으로 시작.
            user = User(
                email=email,
                password_hash=None,  # 소셜 전용 계정(비번 없음)
                nickname=name[:50],
                oauth_provider="google",
                oauth_sub=sub,
                email_verified=True,
            )
            session.add(user)
            await session.flush()
            conv = await _provision_new_user(session, settings, user)

    device, refresh = _issue_session(session, settings, user, body.device)
    await session.commit()

    # bot_conversation_id: 신규는 방금 만든 conv, 기존 사용자는 기존 봇 DM을 조회.
    bot_conversation_id = conv.id if conv is not None else await _bot_conversation_id(session, user.id)
    result = {
        "access_token": create_access_token(user.id, settings),
        "device_id": device.id,
        "user": _user_out(user),
        "bot_conversation_id": bot_conversation_id,
    }
    return _deliver_refresh(request, response, settings, result, refresh, body.use_cookie)


async def _oauth_link_or_create(
    session, settings, *, provider: str, sub: str, email: str | None,
    name: str | None, allow_create_without_email: bool = False,
) -> tuple[User, Conversation | None]:
    """소셜 로그인 공통 계정 매핑 — Google/Apple/Kakao 공유.

    ① (provider, sub) 일치 → 그 사용자 ② 같은 email 사용자 → 연결
    ③ 둘 다 없음 → 신규 생성(approval_status=pending, 관리자 승인 대기).

    email 정책: email이 없으면(Apple 후속 로그인·Kakao 미동의) 신규 생성을 보류하고
    기존 (provider, sub) 연결만 허용. allow_create_without_email=True면 placeholder로 생성(미사용).
    Conversation은 신규 생성 시에만 non-None.
    """
    user = (
        await session.execute(
            select(User).where(User.oauth_provider == provider, User.oauth_sub == sub)
        )
    ).scalars().first()
    if user is not None:
        return user, None

    if email:
        existing = (
            await session.execute(select(User).where(User.email == email))
        ).scalars().first()
        if existing is not None:
            if existing.is_bot:
                raise HTTPException(status_code=401, detail="invalid token")
            existing.oauth_provider = provider
            existing.oauth_sub = sub
            existing.email_verified = True
            return existing, None

    # 신규 생성 경로 — email이 없으면 보수적으로 거부(연결만 허용).
    if not email and not allow_create_without_email:
        raise HTTPException(
            status_code=409,
            detail="이메일 제공 없이는 신규 가입이 불가합니다. 이메일 제공에 동의해 주세요.",
        )

    nickname = (name or (email.split("@")[0] if email else provider))[:50]
    user = User(
        email=email,
        password_hash=None,  # 소셜 전용 계정(비번 없음)
        nickname=nickname,
        oauth_provider=provider,
        oauth_sub=sub,
        email_verified=bool(email),
    )
    session.add(user)
    await session.flush()
    conv = await _provision_new_user(session, settings, user)
    return user, conv


class OAuthAppleIn(BaseModel):
    identity_token: str = Field(min_length=1)
    device: DeviceIn = DeviceIn()
    use_cookie: bool = False


@router.post("/oauth/apple")
async def oauth_apple(
    body: OAuthAppleIn, request: Request, response: Response,
    session: SessionDep, settings: SettingsDep,
):
    """Apple identity_token으로 로그인/가입.

    매핑·가입 승인 정책은 Google과 동일(_oauth_link_or_create 공유).
    Apple email은 첫 로그인에만 올 수 있어 없으면 신규가입 보류(기존 연결만 허용).
    """
    from app.services.oauth_apple import AppleTokenError, verify_apple_identity_token

    if not settings.apple_oauth_client_id_list():
        raise HTTPException(status_code=503, detail="애플 로그인 미설정")

    try:
        claims = await verify_apple_identity_token(settings, body.identity_token)
    except AppleTokenError as e:
        log.info("oauth_apple verify failed: %s", e)
        raise HTTPException(status_code=401, detail="invalid apple token")

    user, conv = await _oauth_link_or_create(
        session, settings,
        provider="apple", sub=claims["sub"], email=claims.get("email"),
        name=claims.get("name"),
    )
    device, refresh = _issue_session(session, settings, user, body.device)
    await session.commit()
    bot_conversation_id = conv.id if conv is not None else await _bot_conversation_id(session, user.id)
    result = {
        "access_token": create_access_token(user.id, settings),
        "device_id": device.id,
        "user": _user_out(user),
        "bot_conversation_id": bot_conversation_id,
    }
    return _deliver_refresh(request, response, settings, result, refresh, body.use_cookie)


class OAuthKakaoIn(BaseModel):
    access_token: str = Field(min_length=1)
    device: DeviceIn = DeviceIn()
    use_cookie: bool = False


@router.post("/oauth/kakao")
async def oauth_kakao(
    body: OAuthKakaoIn, request: Request, response: Response,
    session: SessionDep, settings: SettingsDep,
):
    """Kakao access_token으로 로그인/가입.

    매핑·가입 승인 정책은 Google과 동일(_oauth_link_or_create 공유).
    Kakao email은 동의 항목이라 없을 수 있고, 없으면 신규가입 보류(기존 연결만 허용).
    """
    from app.services.oauth_kakao import KakaoTokenError, verify_kakao_access_token

    if not settings.kakao_app_id.strip():
        raise HTTPException(status_code=503, detail="카카오 로그인 미설정")

    try:
        info = await verify_kakao_access_token(settings, body.access_token)
    except KakaoTokenError as e:
        log.info("oauth_kakao verify failed: %s", e)
        raise HTTPException(status_code=401, detail="invalid kakao token")

    user, conv = await _oauth_link_or_create(
        session, settings,
        provider="kakao", sub=info["sub"], email=info.get("email"),
        name=None,
    )
    device, refresh = _issue_session(session, settings, user, body.device)
    await session.commit()
    bot_conversation_id = conv.id if conv is not None else await _bot_conversation_id(session, user.id)
    result = {
        "access_token": create_access_token(user.id, settings),
        "device_id": device.id,
        "user": _user_out(user),
        "bot_conversation_id": bot_conversation_id,
    }
    return _deliver_refresh(request, response, settings, result, refresh, body.use_cookie)


class OAuthLinkIn(BaseModel):
    """소셜 계정 연동 요청 — provider별로 해당 토큰 필드를 채운다.

    google: id_token / apple: identity_token / kakao: access_token.
    """

    id_token: str | None = None
    identity_token: str | None = None
    access_token: str | None = None


async def _verify_provider_token(settings, provider: str, body: OAuthLinkIn) -> str:
    """provider 토큰을 검증하고 (provider) sub를 반환. 미설정 provider면 503, 무효 토큰이면 401.

    각 provider service를 재사용한다(소셜 로그인과 동일 검증 경로).
    """
    if provider == "google":
        from app.services.oauth_google import GoogleTokenError, verify_google_id_token

        if not settings.google_oauth_client_id_list():
            raise HTTPException(status_code=503, detail="구글 로그인 미설정")
        if not (body.id_token or "").strip():
            raise HTTPException(status_code=422, detail="id_token이 필요합니다")
        try:
            claims = await verify_google_id_token(settings, body.id_token)
        except GoogleTokenError as e:
            log.info("oauth_link google verify failed: %s", e)
            raise HTTPException(status_code=401, detail="invalid google token")
        return claims["sub"]

    if provider == "apple":
        from app.services.oauth_apple import AppleTokenError, verify_apple_identity_token

        if not settings.apple_oauth_client_id_list():
            raise HTTPException(status_code=503, detail="애플 로그인 미설정")
        if not (body.identity_token or "").strip():
            raise HTTPException(status_code=422, detail="identity_token이 필요합니다")
        try:
            claims = await verify_apple_identity_token(settings, body.identity_token)
        except AppleTokenError as e:
            log.info("oauth_link apple verify failed: %s", e)
            raise HTTPException(status_code=401, detail="invalid apple token")
        return claims["sub"]

    if provider == "kakao":
        from app.services.oauth_kakao import KakaoTokenError, verify_kakao_access_token

        if not settings.kakao_app_id.strip():
            raise HTTPException(status_code=503, detail="카카오 로그인 미설정")
        if not (body.access_token or "").strip():
            raise HTTPException(status_code=422, detail="access_token이 필요합니다")
        try:
            info = await verify_kakao_access_token(settings, body.access_token)
        except KakaoTokenError as e:
            log.info("oauth_link kakao verify failed: %s", e)
            raise HTTPException(status_code=401, detail="invalid kakao token")
        return info["sub"]

    raise HTTPException(status_code=404, detail="지원하지 않는 소셜 제공자")


@router.post("/oauth/{provider}/link")
async def oauth_link(
    provider: str, body: OAuthLinkIn, session: SessionDep, settings: SettingsDep, user: UserDep
):
    """현재 로그인 사용자에게 소셜 계정(google/apple/kakao)을 연동한다 — 인증 필요.

    토큰을 provider 검증 → (provider, sub) 추출 → 현재 사용자의 oauth_provider/oauth_sub에 채운다.
    가드: 그 (provider, sub)가 이미 다른 사용자에 연결돼 있으면 409.
    멱등: 현재 사용자가 이미 같은 provider+sub면 그대로 200(no-op).
    """
    if provider not in ("google", "apple", "kakao"):
        raise HTTPException(status_code=404, detail="지원하지 않는 소셜 제공자")

    sub = await _verify_provider_token(settings, provider, body)

    # 그 (provider, sub)에 이미 연결된 사용자가 있는지 확인.
    existing = (
        await session.execute(
            select(User).where(User.oauth_provider == provider, User.oauth_sub == sub)
        )
    ).scalars().first()
    if existing is not None and existing.id != user.id:
        raise HTTPException(status_code=409, detail="이미 다른 계정에 연결된 소셜 계정")
    # 멱등: 이미 현재 사용자에 동일 연결이면 그대로 둔다.
    if not (existing is not None and existing.id == user.id):
        user.oauth_provider = provider
        user.oauth_sub = sub
        await session.commit()
    log.info("oauth_link user_id=%s provider=%s", user.id, provider)
    return {"provider": provider, "linked": True}


async def _bot_conversation_id(session, user_id: str) -> str | None:
    """사용자의 봇 DM 대화 id(가장 오래된 것). 없으면 None."""
    row = (
        await session.execute(
            select(Conversation.id)
            .join(ConversationMember, ConversationMember.conversation_id == Conversation.id)
            .where(
                ConversationMember.user_id == user_id,
                Conversation.type == "bot_dm",
            )
            .order_by(Conversation.id.asc())
            .limit(1)
        )
    ).scalars().first()
    return row


@router.post("/refresh")
async def refresh_tokens(
    body: RefreshIn,
    request: Request,
    response: Response,
    session: SessionDep,
    settings: SettingsDep,
    redis=Depends(get_redis),
):
    # BL-63: refresh에도 IP별 완만한 상한(같은 헬퍼). 토큰 추측·남용 완화.
    await _enforce_rate_limit(
        redis, "refresh:ip", _client_ip(request), settings.refresh_rate_per_ip_min
    )
    # BL-47: 토큰은 body 우선, 없으면 쿠키에서 읽는다(웹). 둘 다 없으면 401.
    cookie_token = request.cookies.get(settings.refresh_cookie_name)
    token = body.refresh_token or cookie_token
    if not token:
        raise HTTPException(status_code=401, detail="invalid refresh token")

    device = (
        await session.execute(
            select(Device).where(Device.refresh_token_hash == hash_refresh_token(token))
        )
    ).scalars().first()
    if device is None:
        raise HTTPException(status_code=401, detail="invalid refresh token")
    expiry = device.last_seen_at + dt.timedelta(days=settings.refresh_token_days)
    if expiry.replace(tzinfo=dt.timezone.utc) < utcnow():
        raise HTTPException(status_code=401, detail="refresh token expired")

    # rotation: 이전 토큰은 즉시 무효
    refresh = new_refresh_token()
    device.refresh_token_hash = hash_refresh_token(refresh)
    device.last_seen_at = utcnow()
    await session.commit()

    # 쿠키로 들어왔거나(웹 마이그레이션 없이 순수 쿠키) use_cookie 옵트인이면 새 쿠키로 회전.
    came_from_cookie = not body.refresh_token and cookie_token is not None
    result = {"access_token": create_access_token(device.user_id, settings)}
    return _deliver_refresh(
        request, response, settings, result, refresh, body.use_cookie or came_from_cookie
    )


@router.post("/logout")
async def logout(request: Request, response: Response, session: SessionDep, settings: SettingsDep):
    """웹 refresh 쿠키 로그아웃 — 쿠키가 가리키는 세션(Device)을 폐기하고 쿠키를 삭제한다.

    쿠키는 브라우저가 자동 전송하므로 인증 헤더가 없어도 된다(자기 쿠키만 무효화 가능).
    모바일 body 방식은 클라이언트가 로컬 토큰을 지우므로 이 엔드포인트가 필수는 아니다.
    """
    token = request.cookies.get(settings.refresh_cookie_name)
    if token:
        await session.execute(
            delete(Device).where(Device.refresh_token_hash == hash_refresh_token(token))
        )
        await session.commit()
    _clear_refresh_cookie(response, settings)
    return {"ok": True}


me_router = APIRouter(tags=["auth"])


async def profile_out(session, user: User) -> dict:
    """앱 계약(프로필 응답): approval_status(pending/approved/rejected) · roles(문자열 배열,
    미승인은 ["visitor"]) · is_full_member(bool). 앱은 값이 없으면 승인 대기로 취급한다."""
    from app.modules.members.models import Member

    roles = sorted(await get_user_roles(session, user))
    member = await session.get(Member, user.member_id) if user.member_id else None
    return {
        **_user_out(user),
        "roles": roles,
        "is_full_member": bool(member is not None and member.is_full_member),
        "is_admin": bool(set(roles) & {"sysadmin", "pastor"}),
    }


@me_router.get("/me")
async def me(user: UserDep, session: SessionDep):
    return await profile_out(session, user)


@router.get("/me")
async def auth_me(user: UserDep, session: SessionDep):
    """/api/v1/me와 동일한 프로필(앱 호환용 별칭 /api/v1/auth/me)."""
    return await profile_out(session, user)


@me_router.post("/me/resend-verification")
async def resend_my_verification(session: SessionDep, settings: SettingsDep, user: UserDep):
    """로그인 상태에서 본인 인증 메일 재발송 (앱 미인증 배너의 재발송 버튼용)."""
    if user.email_verified:
        return {"message": "이미 인증된 계정입니다.", "already_verified": True}
    raw = _issue_verification(session, settings, user)
    await session.commit()
    sent = send_verification_email(
        user.email, user.nickname, _verify_url(settings, raw), settings
    )
    return {"message": "인증 메일을 다시 보냈습니다. 메일함을 확인해주세요.", "sent": sent}


class ProfileUpdateIn(BaseModel):
    bio: str | None = Field(default=None, max_length=300)
    nickname: str | None = Field(default=None, min_length=1, max_length=50)
    timezone: str | None = Field(default=None, max_length=40)
    allow_all_dm: bool | None = None


@me_router.patch("/me")
async def update_me(
    body: ProfileUpdateIn,
    session: SessionDep,
    user: UserDep,
    redis=Depends(get_redis),
):
    """본인 프로필(bio/nickname/timezone/allow_all_dm) 부분 갱신."""
    if body.bio is not None:
        user.bio = body.bio
    if body.nickname is not None:
        user.nickname = body.nickname
    if body.allow_all_dm is not None:
        user.allow_all_dm = body.allow_all_dm
    if body.timezone is not None:
        _validate_timezone(body.timezone)
        user.timezone = body.timezone
    await session.commit()
    # 다른 기기(앱↔웹)에 프로필 변경 실시간 반영.
    await notify_user_updated(redis, user.id, "profile")
    return _user_out(user)


class FcmTokenIn(BaseModel):
    platform: str = "unknown"
    fcm_token: str = Field(min_length=1, max_length=512)


@me_router.post("/devices/fcm")
async def update_fcm_token(body: FcmTokenIn, session: SessionDep, user: UserDep):
    """FCM 토큰 갱신 — 같은 플랫폼의 최근 디바이스를 갱신, 없으면 생성."""
    device = (
        await session.execute(
            select(Device)
            .where(Device.user_id == user.id, Device.platform == body.platform)
            .order_by(Device.last_seen_at.desc())
            .limit(1)
        )
    ).scalars().first()
    if device is None:
        device = Device(user_id=user.id, platform=body.platform)
        session.add(device)
    device.fcm_token = body.fcm_token
    device.last_seen_at = utcnow()
    await session.commit()
    return {"device_id": device.id}


@me_router.delete("/me", status_code=204)
async def delete_me(session: SessionDep, settings: SettingsDep, user: UserDep):
    """회원 탈퇴 — 현재 사용자의 계정과 본인 소유 데이터를 영구 삭제(데이터 삭제권).

    인증만으로 처리한다(별도 confirm/비밀번호 재확인 없음 — 정책 단순화).
    공유/그룹 대화는 보존하고 본인 멤버십·메시지만 제거한다. 모든 디바이스/세션이
    삭제돼 기존 토큰으로는 재접근이 불가하다. 단일 트랜잭션 — 실패 시 롤백.
    성공 시 204(No Content).
    """
    from app.services.account_deletion import delete_user

    try:
        await delete_user(session, settings, user)
        await session.commit()
    except Exception:
        await session.rollback()
        raise
    return None
