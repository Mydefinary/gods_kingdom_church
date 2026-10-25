import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistants/connections_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  Widget buildWidget({
    required String plan,
    List<Map<String, dynamic>> connections = const [],
  }) {
    return ProviderScope(
      overrides: [
        meProvider.overrideWith((_) async => {'plan': plan, 'nickname': '테스트'}),
        connectionsProvider.overrideWith((_) async => connections),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ConnectionsScreen(),
      ),
    );
  }

  testWidgets('무료 플랜 → 잠금 안내 카드 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(plan: 'free'));
    await tester.pumpAndSettle();

    expect(find.text('구독하면 외부 서비스를 연결할 수 있어요'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
  });

  testWidgets('무료 플랜 → 빈 연결 목록 안내 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(plan: 'free'));
    await tester.pumpAndSettle();

    expect(find.text('아직 연결된 서비스가 없어요.'), findsOneWidget);
  });

  testWidgets('유료 플랜(family) → 잠금 안내 카드 없음', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(plan: 'family'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });

  testWidgets('연결 목록 있을 때 서비스 이름 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final fakeConns = [
      {'id': 'c1', 'name': 'Google Calendar', 'kind': 'url', 'url': 'https://gcal.test', 'active': true},
      {'id': 'c2', 'name': 'Notion', 'kind': 'url', 'url': 'https://notion.test', 'active': false},
    ];

    await tester.pumpWidget(buildWidget(plan: 'family', connections: fakeConns));
    await tester.pumpAndSettle();

    expect(find.text('Google Calendar'), findsOneWidget);
    expect(find.text('Notion'), findsOneWidget);
  });

  testWidgets('"연결 추가" FAB 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(plan: 'family'));
    await tester.pumpAndSettle();

    expect(find.text('연결 추가'), findsOneWidget);
  });

  testWidgets('AppBar 제목 "외부 서비스 연결"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(plan: 'free'));
    await tester.pumpAndSettle();

    expect(find.text('외부 서비스 연결'), findsOneWidget);
  });
}
