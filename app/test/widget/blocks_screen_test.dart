import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/profile/block_providers.dart';
import 'package:church_app/features/profile/blocks_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

void main() {
  const bigScreen = Size(800, 1400);

  void sizeUp(WidgetTester tester) {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  Widget build(FakeApiClient api, List<Map<String, dynamic>> blocks) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        blocksProvider.overrideWith((_) async => blocks),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const BlocksScreen(),
      ),
    );
  }

  testWidgets('차단 목록이 비면 안내 문구', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(FakeApiClient(), const []));
    await tester.pumpAndSettle();
    expect(find.text('차단 목록'), findsOneWidget);
    expect(find.textContaining('차단한 사용자가 없어요'), findsOneWidget);
  });

  testWidgets('차단 항목 표시 + 차단 해제 호출', (tester) async {
    sizeUp(tester);
    final api = FakeApiClient();
    await tester.pumpWidget(build(api, [
      {'user_id': 'u1', 'nickname': '홍길동'},
    ]));
    await tester.pumpAndSettle();

    expect(find.text('홍길동'), findsOneWidget);
    expect(find.text('차단 해제'), findsOneWidget);

    await tester.tap(find.text('차단 해제'));
    await tester.pumpAndSettle();

    expect(api.deletedPaths, contains('/blocks/u1'));
  });
}
