import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/contacts/card_edit_screen.dart';
import 'package:church_app/features/contacts/profile_card_view.dart';
import 'package:church_app/features/contacts/qr_card_screen.dart';
import 'package:church_app/features/contacts/qr_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  void sizeUp(WidgetTester tester) {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  testWidgets('내 QR 탭 → QR 이미지 + 명함 편집 버튼 표시', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        myQrProvider.overrideWith((_) async => {
              'token': 'abc123',
              'link': 'https://makingax.com/u/abc123',
              'card': {'name': '홍길동', 'title': '대표'},
            }),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const QrCardScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('QR 명함'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('명함 편집'), findsOneWidget);
    // 명함 미리보기에 이름 표시
    expect(find.text('홍길동'), findsWidgets);
  });

  testWidgets('명함 편집 화면 → 자유 필드 입력란 표시', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        myCardProvider.overrideWith((_) async => {
              'name': '홍길동',
              'title': '대표',
              'org': '메이킹AX',
              'phone': '',
              'email': '',
              'intro': '',
            }),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CardEditScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('명함 편집'), findsOneWidget);
    expect(find.widgetWithText(TextField, '이름'), findsOneWidget);
    expect(find.widgetWithText(TextField, '직함'), findsOneWidget);
    expect(find.widgetWithText(TextField, '소속'), findsOneWidget);
    expect(find.text('저장'), findsOneWidget);
  });

  testWidgets('ProfileCardView → 이름/직함/소속/전화 렌더', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(MaterialApp(
      theme: Krds.light(),
      home: const Scaffold(
        body: ProfileCardView(card: {
          'name': '이순신',
          'title': '제독',
          'org': '수군',
          'phone': '010-0000-0000',
          'intro': '필승',
        }),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('이순신'), findsOneWidget);
    expect(find.textContaining('제독'), findsOneWidget);
    expect(find.text('010-0000-0000'), findsOneWidget);
    expect(find.text('필승'), findsOneWidget);
  });

  test('extractQrToken: 딥링크/쿼리/원문에서 토큰 추출', () {
    expect(extractQrToken('https://makingax.com/u/abc123'), 'abc123');
    expect(extractQrToken('https://makingax.com/add?u=xyz789'), 'xyz789');
    expect(extractQrToken('plaintoken'), 'plaintoken');
    expect(extractQrToken('  '), isNull);
  });
}
