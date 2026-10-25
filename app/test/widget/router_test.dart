import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:church_app/app/router.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:church_app/features/assistants/assistant_directory_screen.dart';
import 'package:church_app/features/auth/login_screen.dart';
import 'package:church_app/features/billing/billing_screen.dart';
import 'package:church_app/features/records/family_tree_screen.dart';
import 'package:church_app/features/records/records_providers.dart';

import '../helpers/fake_api_client.dart';

/// 테스트용 AuthController — 실제 SharedPreferences/HTTP를 타지 않고
/// 고정된 AuthState를 반환한다. (loggedIn 여부를 생성 시점에 결정)
class _FakeAuthController extends AuthController {
  _FakeAuthController(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
}

void main() {
  const loggedOut = AuthState(loading: false);
  const loggedIn = AuthState(loading: false, userId: 'u1', nickname: '테스터');

  Widget buildApp(AuthState auth) {
    return ProviderScope(
      overrides: [
        authProvider.overrideWith(() => _FakeAuthController(auth)),
        apiClientProvider.overrideWithValue(FakeApiClient(routes: const {})),
        // 가계도 화면은 진입 시 데이터를 읽으므로 빈 트리로 고정.
        familyTreeProvider.overrideWith(
          (_) async => {'members': [], 'parent_relations': [], 'spouse_relations': []},
        ),
        upcomingBirthdaysProvider.overrideWith((_) async => []),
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

  testWidgets('미로그인 → 어떤 경로든 /login으로 redirect', (tester) async {
    await tester.pumpWidget(buildApp(loggedOut));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('미로그인 딥링크(/billing) 진입 → /login?from=...에 원경로 보존',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildApp(loggedOut));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.byType(Scaffold).first);
    final router = ProviderScope.containerOf(ctx).read(routerProvider);
    router.go('/billing');
    await tester.pumpAndSettle();

    // 로그인 화면으로 튕기되, 원래 가려던 경로를 from 쿼리로 보존한다.
    expect(find.byType(LoginScreen), findsOneWidget);
    final loc = router.routerDelegate.currentConfiguration.uri.toString();
    expect(loc, contains('/login'));
    expect(loc, contains('from='));
    expect(Uri.parse(loc).queryParameters['from'], '/billing');
  });

  testWidgets('로그인 성공 시 /login?from=/billing → 보존된 경로(/billing)로 복귀',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 이미 로그인된 상태에서 /login?from=/billing 진입을 시뮬레이션 →
    // redirect가 from을 읽어 /billing으로 보낸다.
    await tester.pumpWidget(buildApp(loggedIn));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.byType(Scaffold).first);
    final router = ProviderScope.containerOf(ctx).read(routerProvider);
    router.go('/login?from=%2Fbilling');
    await tester.pumpAndSettle();

    expect(find.byType(BillingScreen), findsOneWidget);
  });

  testWidgets('로그인 상태에서 /records/family 직접 진입 시 FamilyTreeScreen 표시',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildApp(loggedIn));
    await tester.pumpAndSettle();

    // 초기 위치는 /home. 라우터로 /records/family 진입.
    final ctx = tester.element(find.byType(Scaffold).first);
    final router = ProviderScope.containerOf(ctx).read(routerProvider);
    router.go('/records/family');
    await tester.pumpAndSettle();

    expect(find.byType(FamilyTreeScreen), findsOneWidget);
  });

  // 카톡식 "하단 탭 항상 표시" 검증: 셸 안 세부 화면으로 들어가도
  // NavigationBar(하단 4탭)가 유지되어야 한다.
  Future<GoRouter> _pumpAndGetRouter(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildApp(loggedIn));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Scaffold).first);
    return ProviderScope.containerOf(ctx).read(routerProvider);
  }

  testWidgets('비서 화면(/assistants) push 후에도 하단 NavigationBar 유지',
      (tester) async {
    final router = await _pumpAndGetRouter(tester);
    router.push('/assistants');
    await tester.pumpAndSettle();

    expect(find.byType(AssistantDirectoryScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('결제 화면(/billing) push 후에도 하단 NavigationBar 유지',
      (tester) async {
    final router = await _pumpAndGetRouter(tester);
    router.push('/billing');
    await tester.pumpAndSettle();

    expect(find.byType(BillingScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('가계도 세부 화면(/records/family)에서도 하단 NavigationBar 유지',
      (tester) async {
    final router = await _pumpAndGetRouter(tester);
    router.go('/records/family');
    await tester.pumpAndSettle();

    expect(find.byType(FamilyTreeScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
