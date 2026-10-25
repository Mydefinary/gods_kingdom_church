import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'apple_sign_in_service.dart';
import 'google_sign_in_service.dart';
import 'kakao_sign_in_service.dart';
import 'secure_token_store.dart';
import '../config.dart';
import '../../features/assistants/assistant_directory_screen.dart';
import '../../features/billing/billing_screen.dart';
import '../../features/chat/chat_providers.dart';
import '../../features/contacts/dm_request_providers.dart';
import '../../features/contacts/new_chat_screen.dart';
import '../../features/contacts/qr_providers.dart';
import '../../features/dashboard/dashboard_screen.dart';
import '../../features/profile/block_providers.dart';
import '../../features/records/family_share_providers.dart';
import '../../features/records/records_providers.dart';
import '../../features/schedule/schedule_providers.dart';
import '../api/api_client.dart';
import '../widgets/timezones.dart';
import '../ws/ws_client.dart';

/// 초대제 서비스: 소셜 신규 가입에는 초대코드가 필요하다.
/// 서버 `/auth/oauth/{provider}`가 신규 사용자에게 초대코드 없이 오면
/// `403 {"detail":{"code":"invite_required",...}}`를 반환하는데,
/// 그 응답을 일반 실패와 구분하기 위해 이 예외로 변환한다.
/// 호출 측(로그인 화면)은 이걸 잡아 초대코드 입력 다이얼로그를 띄우고,
/// **같은 소셜 토큰을 재사용**해 invite_code와 함께 재요청한다.
class InviteRequiredException implements Exception {
  /// 서버가 준 안내 메시지(없으면 null). 화면 안내에 활용 가능.
  final String? message;
  const InviteRequiredException([this.message]);

  @override
  String toString() => 'InviteRequiredException(${message ?? ''})';
}

/// [ApiException]이 초대코드 필요(403 + detail.code=="invite_required") 응답인지
/// 판별해 그렇다면 [InviteRequiredException]으로 변환한다. 아니면 null.
/// 서버 메시지 본문은 `{"detail":{"code":...,"message":...}}` 형태를 가정하되,
/// 파싱 실패·형태 불일치 시에는 변환하지 않는다(일반 실패로 처리).
InviteRequiredException? _asInviteRequired(ApiException e) {
  if (e.status != 403) return null;
  try {
    final decoded = jsonDecode(e.message);
    if (decoded is Map && decoded['detail'] is Map) {
      final detail = decoded['detail'] as Map;
      if (detail['code'] == 'invite_required') {
        final msg = detail['message'];
        return InviteRequiredException(msg is String ? msg : null);
      }
    }
  } catch (_) {
    // 본문이 JSON이 아니거나 형태가 다르면 초대 필요 신호로 보지 않는다.
  }
  return null;
}

class AuthState {
  final bool loading;
  final String? userId;
  final String? nickname;
  final String? botConversationId;
  final bool emailVerified;

  const AuthState({
    this.loading = true,
    this.userId,
    this.nickname,
    this.botConversationId,
    this.emailVerified = true,
  });

  bool get loggedIn => userId != null;

  AuthState copyWith({
    bool? loading,
    String? userId,
    String? nickname,
    String? botConversationId,
    bool? emailVerified,
  }) =>
      AuthState(
        loading: loading ?? this.loading,
        userId: userId ?? this.userId,
        nickname: nickname ?? this.nickname,
        botConversationId: botConversationId ?? this.botConversationId,
        emailVerified: emailVerified ?? this.emailVerified,
      );
}

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

/// 토큰 보관소(자동 로그인 BL-27) — secure storage 우선, 웹은 prefs 폴백.
/// 테스트에서 in-memory 백엔드로 override 가능.
final tokenStoreProvider = Provider<SecureTokenStore>((_) => SecureTokenStore());

/// 구글 로그인 서비스(BL-07) — 테스트에서 가짜 구현으로 override 가능.
final googleSignInServiceProvider =
    Provider<GoogleSignInService>((_) => PluginGoogleSignInService());

/// 구글 로그인 설정 여부(BL-07). 기본은 컴파일타임 dart-define 기반이지만,
/// 위젯 테스트가 설정/미설정 두 분기를 모두 검증할 수 있도록 provider로 노출.
final googleSignInConfiguredProvider =
    Provider<bool>((_) => AppConfig.googleSignInConfigured);

/// Apple 로그인 서비스 — 테스트에서 가짜 구현으로 override 가능.
final appleSignInServiceProvider =
    Provider<AppleSignInService>((_) => PluginAppleSignInService());

/// Apple 로그인 설정 여부. 위젯 테스트가 설정/미설정 분기를 검증할 수 있도록 노출.
final appleSignInConfiguredProvider =
    Provider<bool>((_) => AppConfig.appleSignInConfigured);

/// Kakao 로그인 서비스 — 테스트에서 가짜 구현으로 override 가능.
final kakaoSignInServiceProvider =
    Provider<KakaoSignInService>((_) => PluginKakaoSignInService());

/// Kakao 로그인 설정 여부(네이티브/웹 키 주입 여부). 위젯 테스트가 분기 검증.
final kakaoSignInConfiguredProvider =
    Provider<bool>((_) => AppConfig.kakaoSignInConfigured);

/// 내 프로필(/me) — bio 등 포함. 편집 후 invalidate로 새로고침.
final meProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/me');
});

/// 프로필 사진 바이트. path = avatar_url 값("/users/{id}/photo").
/// 헤더 인증(getBytes)으로 로딩. 업로드/삭제 후 invalidate(userPhotoProvider(path))로 갱신.
final userPhotoProvider =
    FutureProvider.family<Uint8List?, String>((ref, path) async {
  return ref.read(apiClientProvider).getBytes(path);
});

final wsClientProvider = Provider<WsClient>((ref) {
  final api = ref.watch(apiClientProvider);
  final ws = WsClient(
    tokenProvider: () async => api.accessToken,
    onAuthFailed: () => api.ensureRefreshed(),
  );
  ref.onDispose(ws.close);
  return ws;
});

final authProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    _restore();
    return const AuthState();
  }

  ApiClient get _api => ref.read(apiClientProvider);
  SecureTokenStore get _tokens => ref.read(tokenStoreProvider);

  /// 앱 재실행 시 저장된 refresh 토큰으로 자동 로그인 복원(BL-27).
  /// access 만료여도 ApiClient가 refresh로 1회 갱신 → /me 성공 시 로그인 유지.
  /// 토큰 없음/만료·실패 시 graceful 비로그인(로그인 화면).
  Future<void> _restore() async {
    // BL-47: 웹은 refresh 토큰을 로컬에 저장하지 않고 HttpOnly 쿠키로만 두므로 별도 경로.
    if (kIsWeb) {
      await _restoreWeb();
      return;
    }
    final t = await _tokens.read();
    if (t.access == null || t.refresh == null) {
      state = const AuthState(loading: false);
      return;
    }
    _wireApi();
    _api.accessToken = t.access;
    _api.refreshToken = t.refresh;
    try {
      final me = await _api.get('/me');
      state = AuthState(
        loading: false,
        userId: me['id'] as String,
        nickname: me['nickname'] as String,
        emailVerified: me['email_verified'] != false,
      );
      await ref.read(wsClientProvider).connect();
    } catch (_) {
      // refresh도 실패(만료/폐기) → 저장 토큰을 비우고 로그인 화면으로.
      await _tokens.clear();
      _api.accessToken = null;
      _api.refreshToken = null;
      state = const AuthState(loading: false);
    }
  }

  /// 웹 자동 로그인 복원(BL-47).
  /// refresh 토큰은 HttpOnly 쿠키에 있으므로 로컬 저장 토큰이 없어도 쿠키로 세션을 되살린다.
  /// 과거(쿠키 도입 이전)에 secure storage에 저장된 refresh 토큰이 남아 있으면 그것으로
  /// 한 번 refresh하여 쿠키를 발급받고(마이그레이션) 로컬 저장분을 제거한다.
  Future<void> _restoreWeb() async {
    _wireApi();
    // 1) 이미 쿠키 세션이 있으면 그것으로 access를 갱신(refreshToken 없이 use_cookie).
    var ok = await _api.ensureRefreshed();
    // 2) 실패 시 레거시 저장 토큰으로 쿠키 발급을 시도(마이그레이션 경로).
    if (!ok) {
      final t = await _tokens.read();
      if (t.refresh != null) {
        _api.refreshToken = t.refresh;
        ok = await _api.ensureRefreshed();
      }
    }
    if (ok) {
      try {
        final me = await _api.get('/me');
        // 레거시 저장 토큰 제거(쿠키로 완전 이전) — 이후 XSS로도 refresh 토큰 노출 없음.
        await _tokens.clear();
        _api.refreshToken = null;
        state = AuthState(
          loading: false,
          userId: me['id'] as String,
          nickname: me['nickname'] as String,
          emailVerified: me['email_verified'] != false,
        );
        await ref.read(wsClientProvider).connect();
        return;
      } catch (_) {
        // /me 실패 → 아래 비로그인 처리.
      }
    }
    await _tokens.clear();
    _api.accessToken = null;
    _api.refreshToken = null;
    state = const AuthState(loading: false);
  }

  /// 토큰 회전(refresh) 시 보안 저장소에 갱신분을 반영하고, 만료 시 로그아웃.
  void _wireApi() {
    _api.onTokensRotated = (a, r) async {
      // BL-47: 웹은 refresh 토큰을 HttpOnly 쿠키(서버)로만 두고 access는 메모리로만
      // 유지한다 → 로컬 저장 안 함(XSS 노출 최소화). 모바일만 보안 저장소에 기록.
      if (kIsWeb) return;
      await _tokens.write(access: a, refresh: r);
    };
    _api.onAuthExpired = logout;
  }

  Future<void> register({
    required String email,
    required String password,
    required String nickname,
    required String inviteCode,
    String? timezone,
    String? turnstileToken,
  }) async {
    await _api.post('/auth/register', {
      'email': email,
      'password': password,
      'nickname': nickname,
      'invite_code': inviteCode,
      'timezone': timezone ?? kDefaultTimezone,
      if (turnstileToken != null) 'turnstile_token': turnstileToken,
    });
    await login(email: email, password: password);
  }

  Future<void> login({required String email, required String password}) async {
    _wireApi();
    final res = await _api.post('/auth/login', {
      'email': email,
      'password': password,
      'device': {'platform': 'flutter'},
      // BL-47: 웹은 refresh 토큰을 HttpOnly 쿠키로 받는다(XSS 방어).
      if (kIsWeb) 'use_cookie': true,
    });
    await _applyLoginResult(res);
  }

  /// Google ID 토큰으로 로그인(BL-07).
  /// google_sign_in으로 받은 idToken을 서버 OAuth 엔드포인트로 보내고,
  /// 응답을 일반 로그인과 **동일한** 성공 흐름으로 처리한다.
  /// 서버 미설정 시 503을 던지며, 호출 측에서 안내 처리한다.
  ///
  /// 초대제: 신규 가입에는 초대코드가 필요하다. [inviteCode]가 있으면 함께 보내고,
  /// 없거나 서버가 초대 필요(403 invite_required)를 주면 [InviteRequiredException]을
  /// 던져 호출 측이 코드 입력을 받게 한다(같은 idToken 재사용).
  Future<void> loginWithGoogle(String idToken, {String? inviteCode}) async {
    await _oauthLogin('google', {'id_token': idToken}, inviteCode);
  }

  /// Apple identity 토큰으로 로그인.
  /// sign_in_with_apple로 받은 identityToken을 서버 OAuth 엔드포인트로 보내고,
  /// 응답을 일반 로그인과 **동일한** 성공 흐름으로 처리한다.
  /// 서버 미설정 시 503을 던지며, 호출 측에서 안내 처리한다.
  /// 초대제 흐름은 [loginWithGoogle] 참고.
  Future<void> loginWithApple(String identityToken, {String? inviteCode}) async {
    await _oauthLogin('apple', {'identity_token': identityToken}, inviteCode);
  }

  /// Kakao access 토큰으로 로그인.
  /// kakao_flutter_sdk_user로 받은 accessToken을 서버 OAuth 엔드포인트로 보내고,
  /// 응답을 일반 로그인과 **동일한** 성공 흐름으로 처리한다.
  /// 서버 미설정 시 503을 던지며, 호출 측에서 안내 처리한다.
  /// 초대제 흐름은 [loginWithGoogle] 참고.
  Future<void> loginWithKakao(String accessToken, {String? inviteCode}) async {
    await _oauthLogin('kakao', {'access_token': accessToken}, inviteCode);
  }

  /// 소셜 OAuth 로그인 공용 헬퍼.
  /// [tokenBody]는 provider별 토큰 키(예: {'id_token': ...}).
  /// [inviteCode]가 비어있지 않으면 본문에 `invite_code`를 추가해 신규 가입을 허용.
  /// 서버가 초대 필요(403 invite_required)를 주면 [InviteRequiredException]으로
  /// 변환해 던진다(틀린 코드 재전송 시에도 동일 — 호출 측이 재입력 유도).
  Future<void> _oauthLogin(
    String provider,
    Map<String, dynamic> tokenBody,
    String? inviteCode,
  ) async {
    _wireApi();
    final body = {
      ...tokenBody,
      if (inviteCode != null && inviteCode.isNotEmpty) 'invite_code': inviteCode,
      // BL-47: 웹은 refresh 토큰을 HttpOnly 쿠키로 받는다(XSS 방어).
      if (kIsWeb) 'use_cookie': true,
    };
    try {
      final res = await _api.post('/auth/oauth/$provider', body);
      await _applyLoginResult(res);
    } on ApiException catch (e) {
      final invite = _asInviteRequired(e);
      if (invite != null) throw invite;
      rethrow;
    }
  }

  /// 로그인 응답(access/refresh/user)을 토큰 저장·상태 갱신·WS 연결로 반영.
  /// 일반 로그인과 소셜 로그인이 같은 성공 경로를 타도록 공유한다.
  Future<void> _applyLoginResult(Map<String, dynamic> res) async {
    _api.accessToken = res['access_token'] as String;
    final refresh = res['refresh_token'];
    if (refresh is String) _api.refreshToken = refresh;
    if (kIsWeb) {
      // BL-47: 웹은 refresh 토큰이 응답 body가 아닌 HttpOnly 쿠키로 왔다(또는 없음).
      // 로컬에 저장하지 않고, 과거 저장분(레거시)을 제거한다(마이그레이션).
      await _tokens.clear();
      _api.refreshToken = null;
    } else if (refresh is String) {
      await _tokens.write(access: _api.accessToken!, refresh: refresh);
    }
    final user = res['user'] as Map<String, dynamic>;
    state = AuthState(
      loading: false,
      userId: user['id'] as String,
      nickname: user['nickname'] as String,
      emailVerified: user['email_verified'] != false,
    );
    await ref.read(wsClientProvider).connect();
  }

  /// 로그인한 상태에서 기존 계정에 소셜 계정을 연동한다(이메일이 달라도).
  /// - [provider]: 'google' | 'apple' | 'kakao'.
  /// - [token]: 해당 소셜 sign-in으로 받은 토큰(google=id_token, apple=identity_token,
  ///   kakao=access_token). provider별로 서버가 요구하는 본문 키가 다르다.
  /// 현재 access token 인증 헤더로 `POST /auth/oauth/{provider}/link`를 호출한다.
  /// 성공(200) 시 /me를 무효화해 연동 상태(oauth_providers)를 새로고침한다.
  /// 409(이미 다른 계정에 연결됨)·503(미설정) 등은 [ApiException]으로 호출 측에 전달한다.
  Future<void> linkSocial(String provider, String token) async {
    const bodyKey = {
      'google': 'id_token',
      'apple': 'identity_token',
      'kakao': 'access_token',
    };
    final key = bodyKey[provider];
    if (key == null) {
      throw ArgumentError('지원하지 않는 provider: $provider');
    }
    await _api.post('/auth/oauth/$provider/link', {key: token});
    // 연동 상태 표시(oauth_providers)를 즉시 반영.
    ref.invalidate(meProvider);
  }

  /// 본인 인증 메일 재발송 (미인증 배너의 재발송 버튼용).
  Future<void> resendVerification() async {
    await _api.post('/me/resend-verification', {});
  }

  /// 비밀번호 재설정 메일 요청 (미로그인). enumeration 방지로 서버는 항상 동일 응답.
  Future<void> forgotPassword(String email, {String? turnstileToken}) async {
    await _api.post('/auth/forgot-password', {
      'email': email,
      if (turnstileToken != null) 'turnstile_token': turnstileToken,
    });
  }

  /// 재설정 토큰으로 새 비밀번호 설정 (미로그인). 메일 링크의 token을 그대로 전달.
  Future<void> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    await _api.post('/auth/reset-password', {
      'token': token,
      'new_password': newPassword,
    });
  }

  /// 로그아웃 — 이전 계정 상태를 **즉시(동기적으로)** 모두 정리한다.
  /// (다른 계정으로 로그인했을 때 이전 사용자 정보가 잠시 보이던 stale 버그 방지)
  /// 실제 정리 로직은 [_clearSession]에 있고, 회원 탈퇴([deleteAccount])도 재사용한다.
  Future<void> logout() async {
    await _clearSession();
  }

  /// 회원 탈퇴 — 서버에 현재 계정·데이터 영구 삭제를 요청(`DELETE /api/v1/me`,
  /// 성공 204)한 뒤, 로그아웃과 **동일하게** 세션을 완전히 정리한다.
  /// (토큰 삭제·WS 종료·세션 스코프 프로바이더 invalidate → 라우터가 로그인 화면으로)
  ///
  /// 서버 삭제가 실패하면(네트워크·서버 오류 등) 예외를 그대로 던져 호출 측이
  /// 안내하게 하고, 세션은 **건드리지 않는다**(삭제되지 않았는데 로그아웃되는 혼란 방지).
  Future<void> deleteAccount() async {
    await _api.delete('/me');
    // 삭제 성공(204) → 로그아웃과 동일한 세션 정리.
    await _clearSession();
  }

  /// 로그아웃/탈퇴 공용 세션 정리 — 이전 계정 상태를 **즉시(동기적으로)** 모두 정리.
  /// (다른 계정으로 로그인했을 때 이전 사용자 정보가 잠시 보이던 stale 버그 방지)
  ///
  /// 순서가 중요하다:
  ///   1) 현재 WebSocket 연결을 끊는다(이전 토큰으로 살아있던 실시간 채널 차단).
  ///   2) secure storage(prefs)와 ApiClient에서 토큰 전부 제거 → 이후 요청 무인증.
  ///   3) AuthState를 비로그인으로 리셋(라우터가 /login으로 보냄).
  ///   4) 세션 스코프 Riverpod 프로바이더를 전부 invalidate → 이전 계정의
  ///      대화목록·프로필·미읽음·결제 등 캐시를 폐기. wsClientProvider도 새로
  ///      만들어, 다음 로그인 때 새 토큰으로 깨끗한 연결을 맺게 한다.
  Future<void> _clearSession() async {
    // 0) BL-47: 웹은 서버가 HttpOnly refresh 쿠키를 삭제하도록 로그아웃을 호출한다
    //    (쿠키는 브라우저가 자동 전송). 실패해도 로컬 정리는 계속 진행한다.
    if (kIsWeb) {
      try {
        await _api.post('/auth/logout', {});
      } catch (_) {}
    }

    // 1) 이전 토큰으로 연결된 WS 즉시 종료.
    await ref.read(wsClientProvider).close();

    // 2) 토큰 전부 삭제 (보안 저장소 + 메모리).
    await _tokens.clear();
    _api.accessToken = null;
    _api.refreshToken = null;

    // 3) 인증 상태 리셋 — 라우터가 즉시 로그인 화면으로 전환.
    state = const AuthState(loading: false);

    // 4) 세션 스코프 프로바이더 전부 무효화 → 새 계정 로그인 시 즉시 새 데이터만.
    _invalidateSessionScope();
  }

  /// 현재 세션(계정)에 종속된 모든 프로바이더를 무효화한다.
  /// - wsClientProvider: 닫힌 클라이언트를 폐기하고 새 인스턴스를 만들어,
  ///   이를 watch하는 대화목록·읽음수신·봇상태 등이 새 연결을 다시 구독하게 함.
  /// - 그 외: 이전 계정의 응답 캐시를 폐기(다음 watch 시 새 토큰으로 재요청).
  void _invalidateSessionScope() {
    // WS 클라이언트 자체를 재생성(가장 먼저) → 이를 의존하는 프로바이더 cascade 무효화.
    ref.invalidate(wsClientProvider);

    // 현재 사용자·프로필·사진 캐시.
    ref.invalidate(meProvider);
    ref.invalidate(userPhotoProvider);

    // 대화목록·채팅방·미읽음·답장/편집 대상 등 채팅 세션 상태.
    ref.invalidate(conversationsProvider);
    ref.invalidate(chatRoomProvider);
    ref.invalidate(readReceiptProvider);
    ref.invalidate(replyTargetProvider);
    ref.invalidate(editingTargetProvider);
    ref.invalidate(botStatusProvider);

    // 연락처·대화요청·일정·기록·결제 등 계정 종속 데이터.
    ref.invalidate(contactsProvider);
    ref.invalidate(incomingRequestsProvider);
    ref.invalidate(outgoingRequestsProvider);
    ref.invalidate(incomingRequestCountProvider);
    ref.invalidate(blocksProvider);
    ref.invalidate(assistantsProvider);
    ref.invalidate(tasksProvider);
    ref.invalidate(eventsProvider);
    ref.invalidate(familyTreeProvider);
    ref.invalidate(upcomingBirthdaysProvider);
    // 가계도 열람 공유(BL-11) — 받은/보낸 신청·공유받은 목록 캐시.
    ref.invalidate(incomingSharesProvider);
    ref.invalidate(outgoingSharesProvider);
    ref.invalidate(grantedOwnersProvider);
    ref.invalidate(vehiclesProvider);
    ref.invalidate(subscriptionProvider);
    ref.invalidate(plansProvider);
    ref.invalidate(dashboardProvider);
    ref.invalidate(myQrProvider);
    ref.invalidate(myCardProvider);
  }
}
