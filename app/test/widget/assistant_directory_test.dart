import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistants/assistant_directory_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  final fakeAssistants = [
    {
      'key': 'main',
      'name': '세바스찬',
      'emoji': '🤖',
      'description': '메인 AI 비서',
      'is_main': true,
      'conversation_id': 'conv-main-1',
    },
    {
      'key': 'health',
      'name': '건강 비서',
      'emoji': '💊',
      'description': '건강·약 관리',
      'is_main': false,
      'conversation_id': null,
    },
    {
      'key': 'family',
      'name': '가족 비서',
      'emoji': '👨‍👩‍👧',
      'description': '가족 일정 관리',
      'is_main': false,
      'conversation_id': 'conv-family-1',
    },
  ];

  Widget buildWidget({List<Map<String, dynamic>>? assistants}) {
    return ProviderScope(
      overrides: [
        assistantsProvider.overrideWith((_) async => assistants ?? fakeAssistants),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AssistantDirectoryScreen(),
      ),
    );
  }

  testWidgets('비서 이름 목록 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('세바스찬'), findsOneWidget);
    expect(find.text('건강 비서'), findsOneWidget);
    expect(find.text('가족 비서'), findsOneWidget);
  });

  testWidgets('"외부 서비스 연결" 타일 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('외부 서비스 연결'), findsOneWidget);
  });

  testWidgets('conversation_id 있으면 "열기" 버튼', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    // 세바스찬(conv-main-1), 가족비서(conv-family-1) → '열기' 2개
    expect(find.text('열기'), findsNWidgets(2));
  });

  testWidgets('conversation_id 없으면 "대화 시작" 버튼', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    // 건강비서(conversation_id=null) → '대화 시작' 1개
    expect(find.text('대화 시작'), findsOneWidget);
  });

  testWidgets('메인 비서에 "기본" 배지 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('기본'), findsOneWidget);
  });

  testWidgets('빈 목록 — 아무 비서도 없을 때 에러 없이 렌더', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(assistants: []));
    await tester.pumpAndSettle();

    // 비어도 "외부 서비스 연결" 타일은 있어야 함
    expect(find.text('외부 서비스 연결'), findsOneWidget);
  });

  testWidgets('AppBar 제목 "비서 디렉터리"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('비서 디렉터리'), findsOneWidget);
  });
}
