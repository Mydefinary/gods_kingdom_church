import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/auth/email_unverified_banner.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

void main() {
  const bigScreen = Size(800, 1400);

  void sizeIt(WidgetTester tester) {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  Widget bannerApp({required bool verified}) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(
          FakeApiClient(routes: {
            '/me': {'id': 'u1', 'nickname': '테스터', 'email_verified': verified},
          }),
        ),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: EmailUnverifiedBanner()),
      ),
    );
  }

  testWidgets('미인증 → 배너 + 재발송 버튼 표시', (tester) async {
    sizeIt(tester);
    await tester.pumpWidget(bannerApp(verified: false));
    await tester.pumpAndSettle();

    expect(find.textContaining('이메일 인증'), findsOneWidget);
    expect(find.text('재발송'), findsOneWidget);
  });

  testWidgets('재발송 버튼 탭 → 스낵바 안내', (tester) async {
    sizeIt(tester);
    await tester.pumpWidget(bannerApp(verified: false));
    await tester.pumpAndSettle();

    await tester.tap(find.text('재발송'));
    await tester.pump(); // 스낵바 한 프레임
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('인증 메일을 다시 보냈어요'), findsOneWidget);
  });

  testWidgets('인증 완료 → 배너 숨김', (tester) async {
    sizeIt(tester);
    await tester.pumpWidget(bannerApp(verified: true));
    await tester.pumpAndSettle();

    expect(find.text('재발송'), findsNothing);
    expect(find.textContaining('이메일 인증'), findsNothing);
  });
}
