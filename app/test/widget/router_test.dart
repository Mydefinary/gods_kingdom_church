import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:church_app/app/more_screen.dart';
import 'package:church_app/app/router.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/roles.dart';
import 'package:church_app/core/platform.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/core/widgets/placeholder_screen.dart';
import 'package:church_app/features/admin/admin_home_screen.dart';
import 'package:church_app/features/admin/pending_signups_screen.dart';
import 'package:church_app/features/assistant/ask_church_entry.dart';
import 'package:church_app/features/assistant/ask_church_screen.dart';
import 'package:church_app/features/auth/approval_status_screen.dart';
import 'package:church_app/features/auth/login_screen.dart';
import 'package:church_app/features/home/home_screen.dart';
import 'package:church_app/features/profile/settings_screen.dart';
import 'package:church_app/features/public/about_screen.dart';
import 'package:church_app/features/public/public_menu.dart';
import 'package:church_app/features/public/public_shell.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_api_client.dart';

/// 테스트용 AuthController — 실제 저장소/HTTP를 타지 않고 고정된 AuthState를 반환.
class _FakeAuthController extends AuthController {
  _FakeAuthController(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
}

/// 복원(loading)으로 시작해 테스트가 원하는 시점에 결과 상태로 바꾸는 컨트롤러.
class _LoadingAuthController extends AuthController {
  @override
  AuthState build() => const AuthState();
  void finish(AuthState s) => state = s;
}

const _loggedOut = AuthState(loading: false);
const _pending = AuthState(loading: false, userId: 'u1', nickname: '테스터');
const _rejected = AuthState(
  loading: false,
  userId: 'u1',
  nickname: '테스터',
  access: MemberAccess(status: ApprovalStatus.rejected),
);
const _member = AuthState(
  loading: false,
  userId: 'u1',
  nickname: '테스터',
  access: MemberAccess(status: ApprovalStatus.approved, roles: {Role.member}),
);
const _pastor = AuthState(
  loading: false,
  userId: 'u1',
  nickname: '목사',
  access: MemberAccess(status: ApprovalStatus.approved, roles: {Role.member, Role.pastor}),
);

void main() {
  setUp(() {
    // 셸 첫 진입 시 온보딩 다이얼로그가 뜨지 않게(이미 본 것으로).
    SharedPreferences.setMockInitialValues({'onboarding_seen_v1': true});
  });

  Widget buildApp(AuthState auth, {required bool isWeb, AuthController Function()? controller}) {
    return ProviderScope(
      overrides: [
        authProvider.overrideWith(controller ?? () => _FakeAuthController(auth)),
        isWebProvider.overrideWithValue(isWeb),
        apiClientProvider.overrideWithValue(FakeApiClient(routes: const {
          '/me': {'id': 'u1', 'nickname': '테스터'},
        })),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          final router = ref.watch(routerProvider);
          return MaterialApp.router(
            theme: Krds.light(),
            locale: const Locale('ko'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          );
        },
      ),
    );
  }

  Future<GoRouter> pump(WidgetTester tester, AuthState auth,
      {required bool isWeb, AuthController Function()? controller}) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(buildApp(auth, isWeb: isWeb, controller: controller));
    // 복원 중이면 스플래시 스피너가 계속 돌아 pumpAndSettle이 끝나지 않는다.
    if (controller == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final ctx = tester.element(find.byType(Scaffold).first);
    return ProviderScope.containerOf(ctx).read(routerProvider);
  }

  String locOf(GoRouter r) => r.routerDelegate.currentConfiguration.uri.toString();

  /// 브라우저 주소창에 반영될 주소(push한 화면 포함).
  String urlOf(GoRouter r) => r.routeInformationParser
      .restoreRouteInformation(r.routerDelegate.currentConfiguration)!
      .uri
      .toString();

  group('네이티브 앱 — 로그인 게이트', () {
    testWidgets('비로그인 첫 화면은 로그인', (tester) async {
      await pump(tester, _loggedOut, isWeb: false);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(PublicShell), findsNothing);
    });

    testWidgets('비로그인은 공개 메뉴 경로도 로그인으로(from 보존)', (tester) async {
      final r = await pump(tester, _loggedOut, isWeb: false);
      r.go('/about');
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(Uri.parse(locOf(r)).queryParameters['from'], '/about');
    });

    testWidgets('승인 대기는 가입 상태 화면만', (tester) async {
      final r = await pump(tester, _pending, isWeb: false);
      expect(find.byType(ApprovalStatusScreen), findsOneWidget);
      expect(find.text('승인 대기 중'), findsOneWidget);
      r.go('/prayer');
      await tester.pumpAndSettle();
      expect(find.byType(ApprovalStatusScreen), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });

    testWidgets('거절은 거절 안내', (tester) async {
      await pump(tester, _rejected, isWeb: false);
      expect(find.text('가입이 승인되지 않았어요'), findsOneWidget);
    });

    testWidgets('승인 교인은 하단 탭 5개(홈/메신저/기도/조 모임/더보기)', (tester) async {
      await pump(tester, _member, isWeb: false);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(5));
      for (final label in ['홈', '메신저', '기도', '조 모임', '더보기']) {
        expect(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
            findsOneWidget);
      }
    });

    testWidgets('기도·조 모임 탭은 placeholder("준비 중")', (tester) async {
      await pump(tester, _member, isWeb: false);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('기도')));
      await tester.pumpAndSettle();
      expect(find.text(PlaceholderScreen.comingSoon), findsWidgets);
    });

    testWidgets('로그인 상태에서 /login?from=/settings → 보존된 경로로 복귀', (tester) async {
      final r = await pump(tester, _member, isWeb: false);
      r.go('/login?from=%2Fsettings');
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('외부 주소 from(//evil)은 무시하고 홈으로', (tester) async {
      final r = await pump(tester, _member, isWeb: false);
      r.go('/login?from=%2F%2Fevil.example');
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('성도는 관리자 콘솔 진입 불가 → 홈', (tester) async {
      final r = await pump(tester, _member, isWeb: false);
      r.go('/admin');
      await tester.pumpAndSettle();
      expect(find.byType(AdminHomeScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('담임목사는 관리자 콘솔 진입', (tester) async {
      final r = await pump(tester, _pastor, isWeb: false);
      r.go('/admin');
      await tester.pumpAndSettle();
      expect(find.byType(AdminHomeScreen), findsOneWidget);
    });

    testWidgets('관리자 콘솔 › 가입 승인 대기 진입', (tester) async {
      final r = await pump(tester, _pastor, isWeb: false);
      r.go('/admin');
      await tester.pumpAndSettle();
      await tester.tap(find.text('가입 승인 대기'));
      await tester.pumpAndSettle();
      expect(find.byType(PendingSignupsScreen), findsOneWidget);
    });
  });

  group('웹 — 공개 메뉴 먼저', () {
    testWidgets('비로그인 첫 화면은 공개 메뉴(교회 소개) + 로그인 버튼', (tester) async {
      final r = await pump(tester, _loggedOut, isWeb: true);
      expect(locOf(r), publicHomePath);
      expect(find.byType(AboutScreen), findsOneWidget);
      for (final m in publicMenus) {
        expect(find.widgetWithText(TextButton, m.title), findsOneWidget);
      }
      expect(find.widgetWithText(FilledButton, '로그인'), findsOneWidget);
    });

    testWidgets('공개 메뉴 5개 화면 모두 제목과 "준비 중"', (tester) async {
      final r = await pump(tester, _loggedOut, isWeb: true);
      for (final m in publicMenus) {
        r.go(m.path);
        await tester.pumpAndSettle();
        expect(locOf(r), m.path);
        expect(find.text(PlaceholderScreen.comingSoon), findsOneWidget);
        // 제목은 메뉴 줄 버튼 + 본문 제목 두 곳.
        expect(find.text(m.title), findsNWidgets(2));
      }
    });

    testWidgets('로그인 버튼 → 로그인 화면', (tester) async {
      await pump(tester, _loggedOut, isWeb: true);
      await tester.tap(find.widgetWithText(FilledButton, '로그인'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('비로그인 교인 경로(/prayer) → 로그인', (tester) async {
      final r = await pump(tester, _loggedOut, isWeb: true);
      r.go('/prayer');
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('승인 대기도 공개 메뉴는 열람 가능(방문자 권한)', (tester) async {
      final r = await pump(tester, _pending, isWeb: true);
      expect(find.byType(AboutScreen), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '가입 상태'), findsOneWidget);
      r.go('/home');
      await tester.pumpAndSettle();
      expect(find.byType(ApprovalStatusScreen), findsOneWidget);
    });

    testWidgets('승인 교인 웹: 하단 탭에서 메신저 숨김(앱 전용)', (tester) async {
      final r = await pump(tester, _member, isWeb: true);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(4));
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('메신저')),
          findsNothing);
      r.go('/chat');
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('승인 교인 웹: 더보기 탭 선택이 올바른 브랜치로 간다', (tester) async {
      await pump(tester, _member, isWeb: true);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('더보기')));
      await tester.pumpAndSettle();
      expect(find.byType(MoreScreen), findsOneWidget);
      expect(find.text('공개 메뉴 보기'), findsOneWidget);
    });
  });

  group('교회에 물어보기(/ask) — 공개', () {
    testWidgets('앱 비로그인: 딥링크로 바로 열린다(로그인 게이트 예외)', (tester) async {
      final r = await pump(tester, _loggedOut, isWeb: false);
      r.go('/ask');
      await tester.pumpAndSettle();
      expect(find.byType(AskChurchScreen), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
    });

    testWidgets('앱 비로그인: 로그인 화면의 입구 버튼으로 진입', (tester) async {
      await pump(tester, _loggedOut, isWeb: false);
      await tester.tap(find.text('궁금한 점 물어보기'));
      await tester.pumpAndSettle();
      expect(find.byType(AskChurchScreen), findsOneWidget);
    });

    testWidgets('웹 비로그인: 공개 첫 화면 카드로 진입', (tester) async {
      await pump(tester, _loggedOut, isWeb: true);
      expect(find.byType(AskChurchEntryCard), findsOneWidget);
      await tester.tap(find.byType(AskChurchEntryCard));
      await tester.pumpAndSettle();
      expect(find.byType(AskChurchScreen), findsOneWidget);
    });

    testWidgets('승인 대기 앱: 가입 상태 화면에 갇히지 않는다', (tester) async {
      final r = await pump(tester, _pending, isWeb: false);
      r.go('/ask');
      await tester.pumpAndSettle();
      expect(find.byType(AskChurchScreen), findsOneWidget);
    });

    testWidgets('승인 교인: 홈 카드·더보기 메뉴에 입구가 있다', (tester) async {
      await pump(tester, _member, isWeb: false);
      expect(find.byType(AskChurchEntryCard), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('더보기')));
      await tester.pumpAndSettle();
      expect(find.text('교회에 물어보기'), findsOneWidget);
    });
  });

  group('딥링크 — auth 복원(loading) 동안에도 원래 주소 유지', () {
    Future<(GoRouter, _LoadingAuthController)> pumpLoading(
        WidgetTester tester, {required bool isWeb}) async {
      final c = _LoadingAuthController();
      final r = await pump(tester, _loggedOut, isWeb: isWeb, controller: () => c);
      return (r, c);
    }

    for (final web in [true, false]) {
      testWidgets('${web ? '웹' : '앱'}: 복원 중 /ask 진입 → 복원 후에도 /ask', (tester) async {
        final (r, c) = await pumpLoading(tester, isWeb: web);
        r.go('/ask');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(AskChurchScreen), findsOneWidget);
        c.finish(_loggedOut);
        await tester.pumpAndSettle();
        expect(locOf(r), '/ask');
        expect(find.byType(AskChurchScreen), findsOneWidget);
      });

      testWidgets('${web ? '웹' : '앱'}: 복원 중 /login 진입 → 복원 후에도 /login', (tester) async {
        final (r, c) = await pumpLoading(tester, isWeb: web);
        r.go('/login');
        await tester.pump(const Duration(milliseconds: 50));
        c.finish(_loggedOut);
        await tester.pumpAndSettle();
        expect(locOf(r), '/login');
        expect(find.byType(LoginScreen), findsOneWidget);
      });
    }

    testWidgets('앱: 복원 중 /settings → 스플래시 보존 → 승인 교인이면 /settings', (tester) async {
      final (r, c) = await pumpLoading(tester, isWeb: false);
      r.go('/settings');
      await tester.pump(const Duration(milliseconds: 50));
      expect(Uri.parse(locOf(r)).path, '/splash');
      c.finish(_member);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('웹: 복원 중 /home → 비로그인이면 예전처럼 로그인', (tester) async {
      final (r, c) = await pumpLoading(tester, isWeb: true);
      r.go('/home');
      await tester.pump(const Duration(milliseconds: 50));
      c.finish(_loggedOut);
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });

  testWidgets('웹: 챗봇 입구로 열면 주소창도 /ask', (tester) async {
    final r = await pump(tester, _loggedOut, isWeb: true);
    expect(urlOf(r), publicHomePath);
    await tester.tap(find.byType(AskChurchEntryCard));
    await tester.pumpAndSettle();
    expect(find.byType(AskChurchScreen), findsOneWidget);
    expect(urlOf(r), '/ask');
  });
}
