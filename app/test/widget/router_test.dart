import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:church_app/app/router.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:church_app/features/auth/login_screen.dart';
import 'package:church_app/features/profile/settings_screen.dart';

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

  void sizeIt(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<GoRouter> pumpAndGetRouter(WidgetTester tester, AuthState auth) async {
    sizeIt(tester);
    await tester.pumpWidget(buildApp(auth));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Scaffold).first);
    return ProviderScope.containerOf(ctx).read(routerProvider);
  }

  testWidgets('미로그인 → 어떤 경로든 /login으로 redirect', (tester) async {
    await tester.pumpWidget(buildApp(loggedOut));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('미로그인 딥링크(/settings) 진입 → /login?from=...에 원경로 보존',
      (tester) async {
    final router = await pumpAndGetRouter(tester, loggedOut);
    router.go('/settings');
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    final loc = router.routerDelegate.currentConfiguration.uri.toString();
    expect(Uri.parse(loc).queryParameters['from'], '/settings');
  });

  testWidgets('로그인 상태에서 /login?from=/settings → 보존된 경로로 복귀',
      (tester) async {
    final router = await pumpAndGetRouter(tester, loggedIn);
    router.go('/login?from=%2Fsettings');
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
