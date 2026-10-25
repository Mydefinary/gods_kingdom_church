import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistants/assistant_market_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1600);

  final fakeAssistants = [
    {
      'key': 'main',
      'name': '세바스찬',
      'emoji': '🤖',
      'description': '메인 AI 비서',
      'category': 'general',
      'required_plan': 'free',
      'locale': 'ko',
      'is_main': true,
      'active': true,
    },
    {
      'key': 'health',
      'name': '건강 비서',
      'emoji': '💊',
      'description': '건강·약 관리',
      'category': 'health',
      'required_plan': 'free',
      'locale': 'ko',
      'is_main': false,
      'active': true,
    },
    {
      'key': 'vehicle',
      'name': '차량 비서',
      'emoji': '🚗',
      'description': '차량 정비 관리',
      'category': 'productivity',
      'required_plan': 'pro',
      'locale': 'ko',
      'is_main': false,
      'active': false,
    },
  ];

  Widget buildWidget({List<Map<String, dynamic>>? assistants}) {
    return ProviderScope(
      overrides: [
        myAssistantsProvider
            .overrideWith((_) async => assistants ?? fakeAssistants),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AssistantMarketScreen(),
      ),
    );
  }

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(w);
    await tester.pumpAndSettle();
  }

  testWidgets('AppBar 제목 "비서 마켓"', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('비서 마켓'), findsOneWidget);
  });

  testWidgets('활성/비활성 섹션과 비서 이름 표시', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('세바스찬'), findsOneWidget);
    expect(find.text('건강 비서'), findsOneWidget);
    expect(find.text('차량 비서'), findsOneWidget);
    // 섹션 헤더(개수 포함)
    expect(find.text('내 활성 비서 (2)'), findsOneWidget);
    expect(find.text('마켓에서 추가 (1)'), findsOneWidget);
  });

  testWidgets('활성 비서는 "제거", 비활성 비서는 "추가" 버튼', (tester) async {
    await pump(tester, buildWidget());
    // health(active) → 제거 1개 (main은 잠금이라 버튼 없음)
    expect(find.text('제거'), findsOneWidget);
    // vehicle(inactive) → 추가 1개
    expect(find.text('추가'), findsOneWidget);
  });

  testWidgets('메인 비서는 잠금 아이콘(토글 불가)', (tester) async {
    await pump(tester, buildWidget());
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.text('기본'), findsOneWidget);
  });

  testWidgets('required_plan 배지(pro)와 카테고리 배지 표시', (tester) async {
    await pump(tester, buildWidget());
    // vehicle은 required_plan=pro → '프로' 배지
    expect(find.text('프로'), findsOneWidget);
    // 카테고리 배지
    expect(find.text('건강'), findsOneWidget);
    expect(find.text('생산성'), findsOneWidget);
  });

  testWidgets('전부 활성이면 "마켓에서 추가" 섹션 없음', (tester) async {
    await pump(
      tester,
      buildWidget(assistants: [
        {
          'key': 'main',
          'name': '세바스찬',
          'emoji': '🤖',
          'description': '메인',
          'category': 'general',
          'required_plan': 'free',
          'locale': 'ko',
          'is_main': true,
          'active': true,
        },
      ]),
    );
    expect(find.textContaining('마켓에서 추가'), findsNothing);
    expect(find.text('내 활성 비서 (1)'), findsOneWidget);
  });
}
