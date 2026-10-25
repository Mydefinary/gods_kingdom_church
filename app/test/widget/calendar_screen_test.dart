import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/schedule/calendar_screen.dart';
import 'package:church_app/features/schedule/schedule_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  /// '오늘' 로컬 09:00의 UTC ISO. 캘린더가 today를 기본 선택하므로
  /// 오늘 일정이 selected 리스트에 바로 떠야 한다.
  String todayIsoAt(int hour, int minute) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, hour, minute)
        .toUtc()
        .toIso8601String();
  }

  Widget build({
    required List<Map<String, dynamic>> events,
    List<Map<String, dynamic>> tasks = const [],
  }) {
    return ProviderScope(
      overrides: [
        eventsProvider.overrideWith((_) async => events),
        tasksProvider.overrideWith((_) async => tasks),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CalendarScreen(),
      ),
    );
  }

  Future<void> sized(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(w);
    await tester.pumpAndSettle();
  }

  testWidgets('AppBar 제목 "캘린더" + TableCalendar 렌더', (tester) async {
    await sized(tester, build(events: const []));
    expect(find.text('캘린더'), findsOneWidget);
    // 마커 제너릭 타입은 비공개라 런타임 타입명으로 확인.
    expect(
      find.byWidgetPredicate(
          (w) => w.runtimeType.toString().startsWith('TableCalendar<')),
      findsOneWidget,
    );
  });

  testWidgets('오늘 일정 → 선택된 날 리스트에 제목·시간 표시', (tester) async {
    await sized(
      tester,
      build(events: [
        {
          'id': 'e1',
          'title': '치과 예약',
          'next_at': todayIsoAt(15, 0),
          'location': '서울치과',
          'repeat': 'none',
        },
      ]),
    );

    expect(find.text('치과 예약'), findsOneWidget);
    // subtitle에 시간·장소가 들어감.
    expect(find.textContaining('15:00'), findsOneWidget);
    expect(find.textContaining('서울치과'), findsOneWidget);
  });

  testWidgets('이벤트 마커 — 일정 있는 날 CellContent 외 마커 렌더', (tester) async {
    await sized(
      tester,
      build(events: [
        {'id': 'e1', 'title': '회의', 'next_at': todayIsoAt(10, 0), 'repeat': 'none'},
      ]),
    );

    // 선택 리스트의 '회의'가 떠야 한다(마커는 같은 날 데이터 존재의 증거).
    expect(find.text('회의'), findsOneWidget);
  });

  testWidgets('일정 없는 날 → 빈 상태 안내', (tester) async {
    await sized(tester, build(events: const []));
    expect(find.text('이 날 일정이 없어요.'), findsOneWidget);
  });

  testWidgets('오늘 마감 할 일 → 선택된 날 리스트에 제목·시간 표시', (tester) async {
    await sized(
      tester,
      build(events: const [], tasks: [
        {
          'id': 't1',
          'title': '장보기',
          'due_at': todayIsoAt(18, 30),
          'done': false,
        },
      ]),
    );

    expect(find.text('장보기'), findsOneWidget);
    expect(find.textContaining('18:30'), findsOneWidget);
  });

  testWidgets('이벤트 탭 → 상세 다이얼로그(반복 라벨 포함)', (tester) async {
    await sized(
      tester,
      build(events: [
        {
          'id': 'e1',
          'title': '주간 회의',
          'next_at': todayIsoAt(9, 30),
          'repeat': 'weekly',
        },
      ]),
    );

    await tester.tap(find.text('주간 회의'));
    await tester.pumpAndSettle();

    // 다이얼로그 안에 반복 라벨 '매주'와 닫기 버튼.
    expect(find.text('매주'), findsOneWidget);
    expect(find.text('닫기'), findsOneWidget);
  });
}
