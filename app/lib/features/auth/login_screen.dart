import 'dart:async';

import 'package:cloudflare_turnstile/cloudflare_turnstile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/apple_sign_in_service.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/google_sign_in_service.dart';
import '../../core/auth/kakao_sign_in_service.dart';
import '../../core/config.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/timezones.dart';
import '../assistant/ask_church_entry.dart';

const _kRememberedEmail = 'remembered_email';

/// 로그인 / 회원가입 화면.
///
/// - 상단 전환(로그인 | 회원가입)과 하단 링크("아직 계정이 없으신가요? 회원가입")로 모드를 바꾼다.
/// - 회원가입: 이름(교회에서 부르는 이름)·이메일·비밀번호(8자 이상)+확인·필수 동의 2개(IMP-47).
///   성공하면 바로 로그인되고, 승인 전 상태라 라우터 가드가 가입 상태 화면(/approval)으로 보낸다.
/// - 초대코드는 쓰지 않는다(소셜 로그인 + 관리자 승인 큐, PRD·CLAUDE.md §3).
/// - 이메일 인증 메일이 안 나가도(데모: 메일 키 없음) 가입을 막지 않는다 — 미인증 배너만 남는다.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.initialRegister = false});

  /// true면 회원가입 모드로 연다(테스트·직접 진입용).
  final bool initialRegister;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordConfirm = TextEditingController();
  final _nickname = TextEditingController();
  late bool _registerMode = widget.initialRegister;
  bool _busy = false;
  bool _remember = true;
  // 회원가입 필수 동의(IMP-47) — 둘 다 체크해야 가입 버튼 활성.
  bool _agreeTerms = false;
  bool _agreePrivacy = false;
  String? _error;
  // 409(이미 가입된 이메일)일 때만 true → "로그인하기" 액션을 노출한다.
  bool _emailExists = false;
  String? _turnstileToken;
  // Turnstile 토큰은 1회용 — 가입 실패 시 소비된 토큰을 새로 발급받기 위해
  // 이 컨트롤러의 refreshToken()으로 위젯을 리셋한다(페이지 새로고침 불필요).
  final TurnstileController _turnstileController = TurnstileController();
  StreamSubscription<String>? _googleTokenSub;

  @override
  void initState() {
    super.initState();
    _loadRememberedEmail();
    _prepareWebGoogle();
  }

  /// 웹에서는 GIS 렌더 버튼을 쓰므로, 미리 GIS를 초기화하고 버튼 클릭으로
  /// 도착하는 idToken 스트림을 구독해 서버 로그인으로 연결한다.
  /// 모바일은 커스텀 버튼 + obtainIdToken()이라 이 준비가 필요 없다(no-op).
  /// (분기 기준은 kIsWeb이 아니라 서비스의 usesNativeButton — 테스트 주입 가능)
  Future<void> _prepareWebGoogle() async {
    if (!ref.read(googleSignInConfiguredProvider)) return;
    final svc = ref.read(googleSignInServiceProvider);
    if (svc.usesNativeButton) return; // 모바일: 준비 불필요.
    _googleTokenSub = svc.idTokenStream.listen(_googleLoginWithToken);
    try {
      await svc.ensureReady();
    } catch (_) {
      // GIS 초기화 실패 시 버튼이 안 떠도 화면은 정상 — 조용히 무시.
    }
  }

  @override
  void dispose() {
    _googleTokenSub?.cancel();
    _turnstileController.dispose();
    _email.dispose();
    _password.dispose();
    _passwordConfirm.dispose();
    _nickname.dispose();
    super.dispose();
  }

  Future<void> _loadRememberedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kRememberedEmail);
    if (saved != null && saved.isNotEmpty && mounted) {
      setState(() {
        _email.text = saved;
        _remember = true;
      });
    }
  }

  Future<void> _persistRememberedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    if (_remember) {
      await prefs.setString(_kRememberedEmail, _email.text.trim());
    } else {
      await prefs.remove(_kRememberedEmail);
    }
  }

  /// 로그인/회원가입 모드 전환 — 오류 안내와 검증 표시를 지운다(입력한 이메일은 유지).
  void _setMode(bool register) {
    if (register == _registerMode) return;
    setState(() {
      _registerMode = register;
      _emailExists = false;
      _error = null;
    });
    _formKey.currentState?.reset();
  }

  Future<void> _submit() async {
    // 회원가입은 입력 검증(이름·이메일·비밀번호 8자·확인 일치)을 먼저 통과해야 한다.
    if (_registerMode && !(_formKey.currentState?.validate() ?? false)) return;
    // 안내·오류 문구는 비동기 전에 캡처(BuildContext 교차 참조 회피).
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
      _emailExists = false;
    });
    try {
      final auth = ref.read(authProvider.notifier);
      if (_registerMode) {
        // 가입 성공 시 컨트롤러가 곧바로 로그인한다 → 승인 전이므로 라우터 가드가
        // 가입 상태 화면(/approval)으로 보낸다. 인증 메일 발송 여부와 무관하게 진행.
        await auth.register(
          email: _email.text.trim(),
          password: _password.text,
          nickname: _nickname.text.trim(),
          timezone: kDefaultTimezone,
          turnstileToken: _turnstileToken,
        );
      } else {
        await auth.login(email: _email.text.trim(), password: _password.text);
      }
      await _persistRememberedEmail();
      // 라우터 밖(단독 위젯)에서 쓰일 때를 대비한 안전망 — 가드가 이미 옮겼으면 무시된다.
      if (_registerMode && mounted) {
        final router = GoRouter.maybeOf(context);
        final st = ref.read(authProvider);
        if (router != null && st.loggedIn && !st.approvedMember) {
          final here = router.routerDelegate.currentConfiguration.uri.path;
          if (here != '/approval') router.go('/approval');
        }
      }
    } catch (e) {
      // 가입 모드에서 409면 "이미 가입된 이메일" — 명확한 안내 + 로그인 전환 유도.
      final emailExists =
          _registerMode && e is ApiException && e.status == 409;
      if (!mounted) return;
      setState(() {
        _emailExists = emailExists;
        if (emailExists) {
          _error = l10n.loginRegisterEmailExists;
        } else {
          _error =
              _registerMode ? l10n.loginRegisterFailed : l10n.loginLoginFailed;
        }
      });
      // 가입 실패 시 소비된 Turnstile 토큰을 새로 발급받도록 위젯을 리셋한다.
      if (_registerMode) _resetTurnstile();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 소비된 Turnstile 토큰을 폐기하고 새 토큰을 발급받도록 위젯을 리셋한다.
  /// (토큰은 1회용이라 가입 실패 후 재시도하면 같은 토큰으로 403이 난다)
  /// 새 토큰은 [CloudflareTurnstile.onTokenReceived] 콜백이 다시 채워 준다.
  void _resetTurnstile() {
    setState(() => _turnstileToken = null);
    if (AppConfig.turnstileSiteKey.isEmpty) return;
    try {
      // refreshToken()은 Future지만 완료를 기다릴 필요는 없다(콜백이 토큰 갱신).
      _turnstileController.refreshToken().catchError((_) {});
    } catch (_) {
      // 위젯이 아직 컨트롤러에 연결되지 않았거나 리셋 실패 — 조용히 무시.
    }
  }

  /// 409(이미 가입된 이메일) 안내에서 "로그인하기"를 눌렀을 때:
  /// 입력한 이메일은 그대로 두고 로그인 모드로 전환해 비밀번호만 입력받게 한다.
  void _switchToLogin() => _setMode(false);

  /// Google 로그인(모바일): 커스텀 버튼 탭 → ID 토큰 획득 → 서버 OAuth 로그인.
  /// 웹은 GIS 렌더 버튼을 쓰므로 이 경로 대신 [_googleLoginWithToken]이
  /// idToken 스트림으로 직접 호출된다.
  Future<void> _googleLogin() {
    return _socialLogin(
      label: context.l10n.providerGoogle,
      cancelType: GoogleSignInCancelled,
      obtainToken: () =>
          ref.read(googleSignInServiceProvider).obtainIdToken(),
      submit: (token) =>
          ref.read(authProvider.notifier).loginWithGoogle(token),
    );
  }

  /// 웹 GIS 버튼에서 idToken이 도착했을 때: 서버 OAuth 로그인으로 연결.
  /// (모바일 [_googleLogin]과 동일한 서버 흐름·에러 처리를 공유)
  /// 토큰은 이미 스트림으로 받았으므로 obtainToken은 그 토큰을 그대로 돌려준다.
  Future<void> _googleLoginWithToken(String idToken) {
    if (!mounted) return Future.value();
    return _socialLogin(
      label: context.l10n.providerGoogle,
      cancelType: GoogleSignInCancelled,
      obtainToken: () async => idToken,
      submit: (token) =>
          ref.read(authProvider.notifier).loginWithGoogle(token),
    );
  }

  /// Apple 로그인: identity 토큰 획득 → 서버 OAuth 로그인 → 일반 로그인과 동일 흐름.
  /// 취소는 조용히 무시, 서버 미설정(503)·기타 실패는 안내.
  Future<void> _appleLogin() {
    return _socialLogin(
      label: context.l10n.providerApple,
      cancelType: AppleSignInCancelled,
      obtainToken: () =>
          ref.read(appleSignInServiceProvider).obtainIdentityToken(),
      submit: (token) =>
          ref.read(authProvider.notifier).loginWithApple(token),
    );
  }

  /// 카카오 로그인: access 토큰 획득 → 서버 OAuth 로그인 → 일반 로그인과 동일 흐름.
  /// 취소는 조용히 무시, 서버 미설정(503)·기타 실패는 안내.
  Future<void> _kakaoLogin() {
    return _socialLogin(
      label: context.l10n.providerKakao,
      cancelType: KakaoSignInCancelled,
      obtainToken: () =>
          ref.read(kakaoSignInServiceProvider).obtainAccessToken(),
      submit: (token) =>
          ref.read(authProvider.notifier).loginWithKakao(token),
    );
  }

  /// 소셜 로그인 공용 흐름(Google/Apple/Kakao).
  ///
  /// 1) 소셜 토큰을 받는다([obtainToken]). 사용자가 취소하면([cancelType]) 조용히 종료.
  /// 2) [submit](token)으로 서버 OAuth 로그인. 신규 사용자는 서버가 승인 대기로 만든다.
  /// 3) 503(미설정)·기타 실패는 안내 문구 표시.
  Future<void> _socialLogin({
    required String label,
    required Type cancelType,
    required Future<String> Function() obtainToken,
    required Future<void> Function(String token) submit,
  }) async {
    // 오류 문구는 비동기 전에 캡처(BuildContext 교차 참조 회피).
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await obtainToken();
      await submit(token);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.status == 503
          ? l10n.socialPending(label)
          : l10n.socialFailed(label));
    } catch (e) {
      // 사용자 취소(GoogleSignInCancelled 등)는 에러 아님 — 조용히 종료.
      if (e.runtimeType == cancelType) return;
      if (!mounted) return;
      setState(() => _error = l10n.socialFailed(label));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _validateName(String? v) =>
      (v == null || v.trim().isEmpty) ? context.l10n.loginNameRequired : null;

  String? _validateEmail(String? v) {
    final t = v?.trim() ?? '';
    // 형식은 서버(EmailStr)가 최종 검사 — 여기선 흔한 실수만 거른다.
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t);
    return ok ? null : context.l10n.loginEmailInvalid;
  }

  String? _validatePassword(String? v) =>
      (v == null || v.length < 8) ? context.l10n.loginPasswordTooShort : null;

  String? _validatePasswordConfirm(String? v) =>
      v != _password.text ? context.l10n.loginPasswordMismatch : null;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final consented = _agreeTerms && _agreePrivacy;
    final bodyStyle = theme.textTheme.bodyLarge;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.assistant, size: 56),
                    const SizedBox(height: 8),
                    Text(l10n.appTitle,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium),
                    Text(l10n.appTagline,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 20),
                    // 로그인 | 회원가입 전환(48px 높이 탭 대상).
                    SegmentedButton<bool>(
                      key: const Key('login-mode-switch'),
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        textStyle: theme.textTheme.titleMedium,
                      ),
                      segments: [
                        ButtonSegment(
                            value: false, label: Text(l10n.loginTabLogin)),
                        ButtonSegment(
                            value: true, label: Text(l10n.loginTabRegister)),
                      ],
                      selected: {_registerMode},
                      onSelectionChanged:
                          _busy ? null : (s) => _setMode(s.first),
                    ),
                    const SizedBox(height: 16),
                    if (_registerMode) ...[
                      Text(l10n.loginRegisterIntro,
                          style: bodyStyle, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const Key('register-name'),
                        controller: _nickname,
                        style: bodyStyle,
                        textInputAction: TextInputAction.next,
                        maxLength: 50,
                        decoration: InputDecoration(
                          labelText: l10n.loginNicknameLabel,
                          helperText: l10n.loginNameHelper,
                          counterText: '',
                        ),
                        validator: _validateName,
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextFormField(
                      key: const Key('login-email'),
                      controller: _email,
                      style: bodyStyle,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      decoration: InputDecoration(
                        labelText: l10n.loginEmailLabel,
                        helperText: l10n.loginEmailHelper,
                      ),
                      keyboardType: TextInputType.emailAddress,
                      validator: _registerMode ? _validateEmail : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      key: const Key('login-password'),
                      controller: _password,
                      style: bodyStyle,
                      decoration:
                          InputDecoration(labelText: l10n.loginPasswordLabel),
                      obscureText: true,
                      textInputAction: _registerMode
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onFieldSubmitted: (_) => _registerMode ? null : _submit(),
                      validator: _registerMode ? _validatePassword : null,
                    ),
                    if (_registerMode) ...[
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const Key('register-password-confirm'),
                        controller: _passwordConfirm,
                        style: bodyStyle,
                        decoration: InputDecoration(
                            labelText: l10n.loginPasswordConfirmLabel),
                        obscureText: true,
                        validator: _validatePasswordConfirm,
                      ),
                      if (AppConfig.turnstileSiteKey.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Center(
                          child: CloudflareTurnstile(
                            siteKey: AppConfig.turnstileSiteKey,
                            baseUrl: AppConfig.turnstileBaseUrl,
                            controller: _turnstileController,
                            onTokenReceived: (token) =>
                                setState(() => _turnstileToken = token),
                            onTokenExpired: () =>
                                setState(() => _turnstileToken = null),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      // 필수 동의(IMP-47) — 이용약관 + 개인정보 수집·이용(민감정보 포함).
                      _ConsentCheckbox(
                        key: const Key('consent-terms'),
                        value: _agreeTerms,
                        onChanged: (v) =>
                            setState(() => _agreeTerms = v ?? false),
                        label: l10n.consentTerms,
                        onView: () => context.push('/legal/terms'),
                        viewLabel: l10n.consentView,
                      ),
                      _ConsentCheckbox(
                        key: const Key('consent-privacy'),
                        value: _agreePrivacy,
                        onChanged: (v) =>
                            setState(() => _agreePrivacy = v ?? false),
                        label: l10n.consentPrivacy,
                        onView: () => context.push('/legal/privacy'),
                        viewLabel: l10n.consentView,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 12, top: 2),
                        child: Text(
                          l10n.consentPrivacySensitiveNote,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                    if (!_registerMode)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(l10n.loginRememberEmail, style: bodyStyle),
                        value: _remember,
                        onChanged: (v) =>
                            setState(() => _remember = v ?? false),
                      ),
                    const SizedBox(height: 16),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(_error!,
                              style: bodyStyle?.copyWith(
                                  color: theme.colorScheme.error)),
                        ),
                      ),
                    // 이미 가입된 이메일(409)일 때만 로그인 전환 액션을 노출.
                    if (_emailExists)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _switchToLogin,
                          child: Text(l10n.loginRegisterEmailExistsAction),
                        ),
                      ),
                    // 가입 모드에서 필수 동의가 빠졌으면 이유를 함께 보여 준다.
                    if (_registerMode && !consented)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          l10n.loginConsentRequired,
                          key: const Key('consent-required-hint'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                    FilledButton(
                      key: const Key('login-submit'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52)),
                      // 가입 모드에서는 필수 동의(약관·개인정보) 둘 다 체크해야 활성.
                      onPressed: (_busy || (_registerMode && !consented))
                          ? null
                          : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_registerMode
                              ? l10n.loginSubmitRegister
                              : l10n.loginSubmitLogin),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      key: const Key('login-mode-link'),
                      onPressed: _busy ? null : () => _setMode(!_registerMode),
                      child: Text(_registerMode
                          ? l10n.loginToggleToLogin
                          : l10n.loginToggleToRegister),
                    ),
                    if (!_registerMode)
                      TextButton(
                        onPressed: () => context.push('/forgot-password'),
                        child: Text(l10n.loginForgotPassword),
                      ),
                    // 로그인 전에도 쓸 수 있는 공개 챗봇(네이티브 앱은 이 화면이 첫 화면).
                    TextButton.icon(
                      onPressed: () => context.push(askChurchPath),
                      icon: const Icon(Icons.chat_bubble_outline),
                      label: Text(l10n.loginAskChurch),
                    ),
                    if (!_registerMode) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Expanded(child: Divider()),
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(l10n.loginOrDivider,
                                style: theme.textTheme.bodySmall),
                          ),
                          const Expanded(child: Divider()),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Builder(builder: (context) {
                        final googleConfigured =
                            ref.watch(googleSignInConfiguredProvider);
                        final appleConfigured =
                            ref.watch(appleSignInConfiguredProvider);
                        final kakaoConfigured =
                            ref.watch(kakaoSignInConfiguredProvider);
                        // 웹은 google_sign_in 7.x가 authenticate()를 지원하지 않아
                        // GIS가 렌더한 공식 버튼을 노출한다(클릭→idToken 스트림).
                        // 모바일은 기존 커스텀 버튼 + obtainIdToken() 유지.
                        final googleSvc = ref.watch(googleSignInServiceProvider);
                        final useNativeGoogle = googleSvc.usesNativeButton;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (useNativeGoogle)
                              _GoogleSignInButton(
                                enabled: googleConfigured && !_busy,
                                onPressed: _googleLogin,
                              )
                            else if (googleConfigured)
                              // GIS 렌더 버튼은 자체 폭을 가지므로 가운데 정렬.
                              Center(child: googleSvc.buildWebButton()),
                            if (!googleConfigured)
                              _PendingNotice(l10n.loginGooglePending),
                            const SizedBox(height: 10),
                            _AppleSignInButton(
                              enabled: appleConfigured && !_busy,
                              onPressed: _appleLogin,
                            ),
                            if (!appleConfigured)
                              _PendingNotice(l10n.loginApplePending),
                            const SizedBox(height: 10),
                            _KakaoSignInButton(
                              enabled: kakaoConfigured && !_busy,
                              onPressed: _kakaoLogin,
                            ),
                            if (!kakaoConfigured)
                              _PendingNotice(l10n.loginKakaoPending),
                          ],
                        );
                      }),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Google 브랜드 가이드라인에 준하는 로그인 버튼.
/// 흰 배경 + 컬러 "G" 마크 + "Google로 로그인" 라벨. 미설정 시 비활성.
class _GoogleSignInButton extends StatelessWidget {
  const _GoogleSignInButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: enabled ? onPressed : null,
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF1F1F1F),
        disabledForegroundColor: Colors.black38,
        side: const BorderSide(color: Color(0xFFDADCE0)),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const _GoogleGLogo(size: 18),
          const SizedBox(width: 12),
          Text(context.l10n.loginGoogleButton,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

/// 소셜 로그인 미설정 시 버튼 아래 표시하는 "준비 중" 안내 문구.
class _PendingNotice extends StatelessWidget {
  const _PendingNotice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// 회원가입 필수 동의 체크박스 한 줄(IMP-47).
/// 좌측 체크박스 + 라벨(탭 시 토글) + 우측 "보기" 링크(약관 전문으로 이동).
class _ConsentCheckbox extends StatelessWidget {
  const _ConsentCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    required this.onView,
    required this.viewLabel,
  });

  final bool value;
  final ValueChanged<bool?> onChanged;
  final String label;
  final VoidCallback onView;
  final String viewLabel;

  @override
  Widget build(BuildContext context) {
    // NFR-08: 체크 영역·보기 링크 모두 48px 이상 탭 대상, 본문 크기 라벨.
    return Row(
      children: [
        Expanded(
          child: MergeSemantics(
            child: InkWell(
              onTap: () => onChanged(!value),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Checkbox(value: value, onChanged: onChanged),
                    Expanded(
                      child: Text(label,
                          style: Theme.of(context).textTheme.bodyLarge),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        TextButton(
          onPressed: onView,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            minimumSize: const Size(48, 48),
          ),
          child: Semantics(
            label: '$label $viewLabel',
            excludeSemantics: true,
            child: Text(viewLabel),
          ),
        ),
      ],
    );
  }
}

/// Apple HIG에 준하는 로그인 버튼.
/// 검정 배경 + 흰색 Apple 로고 + "Apple로 로그인" 라벨. 미설정 시 비활성.
class _AppleSignInButton extends StatelessWidget {
  const _AppleSignInButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: enabled ? onPressed : null,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Colors.black26,
        disabledForegroundColor: Colors.white70,
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // 폰트에 포함된 Apple 로고 글리프 대신 코드로 그려 플랫폼 의존 제거.
          const _AppleLogo(size: 18, color: Colors.white),
          const SizedBox(width: 12),
          Text(context.l10n.loginAppleButton,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: Colors.white, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

/// Apple 로고를 코드로 근사하게 그린다(에셋 png 추가 금지 제약 대응).
class _AppleLogo extends StatelessWidget {
  const _AppleLogo({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _AppleLogoPainter(color)),
    );
  }
}

class _AppleLogoPainter extends CustomPainter {
  _AppleLogoPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // 잎(leaf) — 상단의 작은 곡선.
    final leaf = Path()
      ..moveTo(w * 0.58, h * 0.05)
      ..cubicTo(
          w * 0.62, h * 0.18, w * 0.55, h * 0.27, w * 0.45, h * 0.27)
      ..cubicTo(
          w * 0.44, h * 0.15, w * 0.5, h * 0.07, w * 0.58, h * 0.05)
      ..close();
    canvas.drawPath(leaf, paint);

    // 본체 — 두 잎(lobe)으로 이뤄진 사과 실루엣을 근사.
    final body = Path()
      ..moveTo(w * 0.5, h * 0.30)
      ..cubicTo(w * 0.30, h * 0.22, w * 0.08, h * 0.40, w * 0.08, h * 0.62)
      ..cubicTo(w * 0.08, h * 0.86, w * 0.28, h * 1.02, w * 0.40, h * 0.96)
      ..cubicTo(w * 0.46, h * 0.93, w * 0.54, h * 0.93, w * 0.60, h * 0.96)
      ..cubicTo(w * 0.72, h * 1.02, w * 0.92, h * 0.86, w * 0.92, h * 0.62)
      ..cubicTo(w * 0.92, h * 0.40, w * 0.70, h * 0.22, w * 0.50, h * 0.30)
      ..close();
    canvas.drawPath(body, paint);
  }

  @override
  bool shouldRepaint(covariant _AppleLogoPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 카카오 디자인 가이드에 준하는 로그인 버튼.
/// 노란색(#FEE500) 배경 + 갈색 라벨 "카카오 로그인". 미설정 시 비활성.
class _KakaoSignInButton extends StatelessWidget {
  const _KakaoSignInButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  static const _kakaoYellow = Color(0xFFFEE500);
  static const _kakaoLabel = Color(0xD9000000); // 검정 85%.

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: enabled ? onPressed : null,
      style: FilledButton.styleFrom(
        backgroundColor: _kakaoYellow,
        foregroundColor: _kakaoLabel,
        disabledBackgroundColor: _kakaoYellow.withValues(alpha: 0.4),
        disabledForegroundColor: _kakaoLabel.withValues(alpha: 0.4),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const _KakaoBubbleLogo(size: 18, color: _kakaoLabel),
          const SizedBox(width: 12),
          Text(context.l10n.loginKakaoButton,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: _kakaoLabel, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

/// 카카오 말풍선 로고를 코드로 근사하게 그린다(에셋 png 추가 금지 제약 대응).
class _KakaoBubbleLogo extends StatelessWidget {
  const _KakaoBubbleLogo({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _KakaoBubblePainter(color)),
    );
  }
}

class _KakaoBubblePainter extends CustomPainter {
  _KakaoBubblePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // 둥근 말풍선 본체.
    final bubble = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, h * 0.08, w, h * 0.72),
      Radius.circular(w * 0.32),
    );
    canvas.drawRRect(bubble, paint);

    // 좌하단으로 뻗는 말풍선 꼬리.
    final tail = Path()
      ..moveTo(w * 0.28, h * 0.72)
      ..lineTo(w * 0.16, h * 0.98)
      ..lineTo(w * 0.46, h * 0.74)
      ..close();
    canvas.drawPath(tail, paint);
  }

  @override
  bool shouldRepaint(covariant _KakaoBubblePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 구글 "G" 로고를 코드로 그린다(에셋 png 추가 금지 제약 대응).
class _GoogleGLogo extends StatelessWidget {
  const _GoogleGLogo({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GoogleGPainter()),
    );
  }
}

class _GoogleGPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = w * 0.22;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      w - stroke,
      h - stroke,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;

    // 구글 4색 호(파랑/빨강/노랑/초록)를 원형으로 배치.
    const arcs = [
      (start: -0.35, sweep: 1.5, color: Color(0xFF4285F4)), // 파랑
      (start: 1.15, sweep: 1.5, color: Color(0xFF34A853)), // 초록
      (start: 2.65, sweep: 1.2, color: Color(0xFFFBBC05)), // 노랑
      (start: 3.85, sweep: 1.3, color: Color(0xFFEA4335)), // 빨강
    ];
    for (final a in arcs) {
      paint.color = a.color;
      canvas.drawArc(rect, a.start, a.sweep, false, paint);
    }
    // "G"의 가로 막대(파랑) — 중앙에서 오른쪽으로.
    final bar = Paint()
      ..color = const Color(0xFF4285F4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawLine(
      Offset(w * 0.52, h / 2),
      Offset(w - stroke / 2, h / 2),
      bar,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
