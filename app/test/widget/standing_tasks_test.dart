import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistants/assistant_directory_screen.dart';
import 'package:church_app/features/schedule/standing_tasks_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  final fakeTasks = [
    {
      'id': 'st-1',
      'instruction': '이번주 일정 정리해줘',
      'schedule_kind': 'weekly',
      'weekday': 0, // 월요일
      'at_time': '09:00',
      'assistant_key': 'schedule',
      'active': true,
    },
    {
      'id': 'st-2',
      'instruction': '건강 약 복용 체크',
      'schedule_kind': 'daily',
      'at_time': '08:30',
      'assistant_key': 'health',
      'active': false,
    },
    {
      'id': 'st-3',
      'instruction': '월급 입금 확인',
      'schedule_kind': 'monthly',
      'day_of_month': 25,
      'at_time': '10:00',
      'assistant_key': 'main',
      'active': true,
    },
  ];

  final fakeAssistants = [
    {'key': 'main', 'name': '세바스찬'},
    {'key': 'schedule', 'name': '일정 비서'},
    {'key': 'health', 'name': '건강 비서'},
  ];

  Widget buildWidget({List<Map<String, dynamic>>? tasks}) {
    return ProviderScope(
      overrides: [
        standingTasksProvider.overrideWith((_) async => tasks ?? fakeTasks),
        assistantsProvider.overrideWith((_) async => fakeAssistants),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const StandingTasksScreen(),
      ),
    );
  }

  testWidgets('정기 업무 지시 내용 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('이번주 일정 정리해줘'), findsOneWidget);
    expect(find.text('건강 약 복용 체크'), findsOneWidget);
    expect(find.text('월급 입금 확인'), findsOneWidget);
  });

  testWidgets('주간 스케줄 라벨 — "매주 월요일 09:00" 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    // 화면 안내 텍스트에도 '매주 월요일'이 있으므로 findsAtLeastNWidgets 사용
    expect(find.textContaining('매주 월요일'), findsAtLeastNWidgets(1));
    // 실제 subtitle에 '09:00'이 있어야 함
    expect(find.textContaining('09:00'), findsAtLeastNWidgets(1));
  });

  testWidgets('매일 스케줄 라벨 — "매일" 포함', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.textContaining('매일'), findsAtLeastNWidgets(1));
  });

  testWidgets('매월 스케줄 라벨 — "매월 25일" 포함', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.textContaining('매월 25일'), findsOneWidget);
  });

  testWidgets('빈 목록 → "등록된 정기 업무가 없어요." 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(tasks: []));
    await tester.pumpAndSettle();

    expect(find.text('등록된 정기 업무가 없어요.'), findsOneWidget);
  });

  testWidgets('AppBar 제목 "정기 업무"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('정기 업무'), findsOneWidget);
  });

  testWidgets('"정기 업무 추가" FAB 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('정기 업무 추가'), findsOneWidget);
  });

  testWidgets('Switch 위젯 — active 항목 수 만큼 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    // 3개 업무 → Switch 3개
    expect(find.byType(Switch), findsNWidgets(3));
  });
}
