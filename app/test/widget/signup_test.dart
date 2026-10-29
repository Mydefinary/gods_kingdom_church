import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/app/router.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/secure_token_store.dart';
import 'package:church_app/core/platform.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/core/ws/ws_client.dart';
import 'package:church_app/features/auth/approval_status_screen.dart';
import 'package:church_app/features/auth/login_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_api_client.dart';
import '../helpers/l10n_app.dart';

/// 실제 소켓을 열지 않는 WsClient.
class _FakeWsClient extends WsClient {
  _FakeWsClient() : super(tokenProvider: () async => null);
  @override
  Future<void> connect() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> reconnect() async {}
}

/// 가입·로그인 호출을 기록하는 가짜 API. 가입 후 로그인 응답은 승인 대기(pending) 사용자.
class _SignupApi extends FakeApiClient {
  final List<(String, Map<String, dynamic>)> posts = [];
  int registerStatus = 201;

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    posts.add((path, body));
    if (path == '/auth/register') {
      if (registerStatus == 409) throw ApiException(409, 'email exists');
      return {'id': 'u-new'};
    }
    if (path == '/auth/login') {
      return {
        'access_token': 'a',
        'refresh_token': 'r',
        'user': {
          'id': 'u-new',
          'nickname': '김성도',
          // 데모: 인증 메일 미발송 → 미인증이어도 가입 흐름은 막히지 않아야 한다.
          'email_verified': false,
          'approval_status': 'pending',
          'roles': ['visitor'],
        },
      };
    }
    return {};
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'onboarding_seen_v1': true});
  });

  void sizeIt(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  List<Override> overrides(ApiClient api) => [
        apiClientProvider.overrideWithValue(api),
        wsClientProvider.overrideWithValue(_FakeWsClient()),
        tokenStoreProvider.overrideWithValue(
          SecureTokenStore(backend: InMemoryTokenBackend()),
        ),
        googleSignInConfiguredProvider.overrideWithValue(false),
        appleSignInConfiguredProvider.overrideWithValue(false),
        kakaoSignInConfiguredProvider.overrideWithValue(false),
      ];

  Widget standalone(ApiClient api, {bool register = true}) => ProviderScope(
        overrides: overrides(api),
        child: L10nApp(home: LoginScreen(initialRegister: register)),
      );

  Future<void> fillForm(
    WidgetTester tester, {
    String name = '김성도',
    String email = 'saint@example.com',
    String password = 'password123',
    String? confirm,
  }) async {
    await tester.enterText(find.byKey(const Key('register-name')), name);
    await tester.enterText(find.byKey(const Key('login-email')), email);
    await tester.enterText(find.byKey(const Key('login-password')), password);
    await tester.enterText(
        find.byKey(const Key('register-password-confirm')), confirm ?? password);
  }

  Future<void> agreeAll(WidgetTester tester) async {
    for (final k in ['consent-terms', 'consent-privacy']) {
      final box = find.descendant(
          of: find.byKey(Key(k)), matching: find.byType(Checkbox));
      await tester.ensureVisible(box);
      await tester.tap(box);
      await tester.pump();
    }
  }

  FilledButton submitButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const Key('login-submit')));

  testWidgets('초대코드 입력·버튼은 어디에도 없다', (tester) async {
    sizeIt(tester);
    await tester.pumpWidget(standalone(FakeApiClient(), register: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('초대'), findsNothing);
    // 회원가입 모드로 바꿔도 없다.
    await tester.tap(find.text('아직 계정이 없으신가요? 회원가입'));
    await tester.pumpAndSettle();
    expect(find.textContaining('초대'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('로그인 ↔ 회원가입 전환(상단 전환·하단 링크)', (tester) async {
    sizeIt(tester);
    await tester.pumpWidget(standalone(FakeApiClient(), register: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('login-mode-switch')), findsOneWidget);
    expect(find.byKey(const Key('register-name')), findsNothing);
    // 궁금한 점 물어보기 링크는 로그인 화면에 유지.
    expect(find.text('궁금한 점 물어보기'), findsOneWidget);

    await tester.tap(find.descendant(
        of: find.byKey(const Key('login-mode-switch')),
        matching: find.text('회원가입')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('register-name')), findsOneWidget);
    expect(find.text('이름'), findsOneWidget);
    expect(find.text('비밀번호 확인'), findsOneWidget);
    expect(find.text('궁금한 점 물어보기'), findsOneWidget);

    await tester.tap(find.text('이미 계정이 있으신가요? 로그인'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('register-name')), findsNothing);
  });

  testWidgets('필수 동의가 빠지면 가입 버튼 비활성 + 안내', (tester) async {
    sizeIt(tester);
    final api = _SignupApi();
    await tester.pumpWidget(standalone(api));
    await tester.pumpAndSettle();
    await fillForm(tester);
    await tester.pump();
    expect(submitButton(tester).onPressed, isNull);
    expect(find.byKey(const Key('consent-required-hint')), findsOneWidget);

    // 하나만 동의해도 여전히 비활성.
    final terms = find.descendant(
        of: find.byKey(const Key('consent-terms')), matching: find.byType(Checkbox));
    await tester.tap(terms);
    await tester.pump();
    expect(submitButton(tester).onPressed, isNull);
    expect(api.posts, isEmpty);
  });

  testWidgets('비밀번호 확인이 다르면 오류 표시, 가입 요청 안 보냄', (tester) async {
    sizeIt(tester);
    final api = _SignupApi();
    await tester.pumpWidget(standalone(api));
    await tester.pumpAndSettle();
    await fillForm(tester, password: 'password123', confirm: 'password999');
    await agreeAll(tester);
    expect(submitButton(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();
    expect(find.text('비밀번호가 일치하지 않아요'), findsOneWidget);
    expect(api.posts, isEmpty);
  });

  testWidgets('이름 누락·짧은 비밀번호·잘못된 이메일은 검증 오류', (tester) async {
    sizeIt(tester);
    final api = _SignupApi();
    await tester.pumpWidget(standalone(api));
    await tester.pumpAndSettle();
    await fillForm(tester, name: '  ', email: 'not-an-email', password: 'short');
    await agreeAll(tester);
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();
    expect(find.text('이름을 입력해 주세요'), findsOneWidget);
    expect(find.text('이메일 주소를 확인해 주세요'), findsOneWidget);
    expect(find.text('비밀번호는 8자 이상이어야 해요'), findsOneWidget);
    expect(api.posts, isEmpty);
  });

  testWidgets('이미 가입된 이메일(409) → 안내 + 로그인 전환', (tester) async {
    sizeIt(tester);
    final api = _SignupApi()..registerStatus = 409;
    await tester.pumpWidget(standalone(api));
    await tester.pumpAndSettle();
    await fillForm(tester);
    await agreeAll(tester);
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();
    expect(find.text('이미 가입된 이메일이에요'), findsOneWidget);
    await tester.tap(find.text('로그인하기'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('register-name')), findsNothing);
  });

  testWidgets('가입 성공 → 자동 로그인 → 가입 상태 화면(접수 안내 + 이용 가능 안내)',
      (tester) async {
    sizeIt(tester);
    final api = _SignupApi();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        ...overrides(api),
        isWebProvider.overrideWithValue(false),
      ],
      child: Consumer(builder: (context, ref, _) {
        return MaterialApp.router(
          theme: Krds.light(),
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: ref.watch(routerProvider),
        );
      }),
    ));
    await tester.pumpAndSettle();
    // 앱 비로그인 첫 화면 = 로그인 게이트.
    expect(find.byType(LoginScreen), findsOneWidget);

    await tester.tap(find.text('아직 계정이 없으신가요? 회원가입'));
    await tester.pumpAndSettle();
    await fillForm(tester, name: ' 김성도 ', email: ' saint@example.com ');
    await agreeAll(tester);
    await tester.ensureVisible(find.byKey(const Key('login-submit')));
    await tester.tap(find.byKey(const Key('login-submit')));
    await tester.pumpAndSettle();

    // 가입 → 바로 로그인.
    expect(api.posts.map((p) => p.$1).toList(), ['/auth/register', '/auth/login']);
    final reg = api.posts.first.$2;
    expect(reg['email'], 'saint@example.com');
    expect(reg['nickname'], '김성도');
    expect(reg['password'], 'password123');
    expect(reg.containsKey('invite_code'), isFalse);
    // Turnstile 위젯이 없으면(사이트 키 미설정) 토큰을 보내지 않는다.
    expect(reg.containsKey('turnstile_token'), isFalse);

    // 승인 대기 → 가입 상태 화면.
    expect(find.byType(ApprovalStatusScreen), findsOneWidget);
    expect(find.textContaining('가입이 접수되었습니다'), findsOneWidget);
    expect(find.textContaining('교회 관리자가 확인한 뒤 교인 공간이 열립니다'), findsOneWidget);
    expect(find.byKey(const Key('approval-meanwhile')), findsOneWidget);
    expect(find.textContaining('교회에 물어보기'), findsWidgets);
  });
}
