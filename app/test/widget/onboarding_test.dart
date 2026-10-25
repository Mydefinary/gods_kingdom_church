import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/onboarding/onboarding.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// IMP-01: 첫 진입 온보딩 — 최초 1회만 노출되고, 플래그 설정 후엔 뜨지 않는다.
void main() {
  /// 첫 프레임 이후 maybeShowOnboarding을 호출하는 최소 셸.
  Widget host(GoRouter router) => MaterialApp.router(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      );

  GoRouter buildRouter() => GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted) maybeShowOnboarding(context);
              });
              return const Scaffold(body: Center(child: Text('홈')));
            },
          ),
          GoRoute(
            path: '/assistants/market',
            builder: (_, _) =>
                const Scaffold(body: Center(child: Text('마켓 화면'))),
          ),
        ],
      );

  testWidgets('최초 진입 시 온보딩 카드가 1회 노출된다', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(host(buildRouter()));
    await tester.pumpAndSettle();

    // 첫 인트로 카드의 제목이 보인다.
    expect(find.text('사람과 비서, 따로 대화해요'), findsOneWidget);
    expect(find.text('다음'), findsOneWidget);

    // 건너뛰기로 닫으면 '본 것'으로 플래그가 저장된다(닫힌 뒤 기록).
    await tester.tap(find.text('건너뛰기'));
    await tester.pumpAndSettle();

    expect(find.text('사람과 비서, 따로 대화해요'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(onboardingSeenKey), true);
  });

  testWidgets('이미 본 사용자는 온보딩이 다시 뜨지 않는다', (tester) async {
    SharedPreferences.setMockInitialValues({onboardingSeenKey: true});

    await tester.pumpWidget(host(buildRouter()));
    await tester.pumpAndSettle();

    expect(find.text('사람과 비서, 따로 대화해요'), findsNothing);
    expect(find.text('홈'), findsOneWidget);
  });

  testWidgets('마지막 장의 "비서 추가"는 비서 마켓으로 이동한다', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(host(buildRouter()));
    await tester.pumpAndSettle();

    // 마지막 장까지 진행.
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();

    expect(find.text('비서 추가'), findsOneWidget);
    await tester.tap(find.text('비서 추가'));
    await tester.pumpAndSettle();

    expect(find.text('마켓 화면'), findsOneWidget);
  });
}
