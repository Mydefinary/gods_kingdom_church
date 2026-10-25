import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/schedule/calendar_screen.dart';
import 'package:church_app/features/schedule/device_calendar_source.dart';
import 'package:church_app/features/schedule/schedule_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

/// 플랫폼 채널 없이 권한/이벤트 흐름을 검증하기 위한 Fake.
class _FakeSource implements DeviceCalendarSource {
  _FakeSource({
    this.supported = true,
    this.permission = CalendarPermissionResult.granted,
    this.events = const [],
  });

  final bool supported;
  final CalendarPermissionResult permission;
  final List<LocalCalendarEvent> events;

  @override
  bool get isSupported => supported;

  @override
  Future<bool> hasPermission() async =>
      permission == CalendarPermissionResult.granted;

  @override
  Future<CalendarPermissionResult> requestPermission() async => permission;

  @override
  Future<List<LocalCalendarEvent>> fetchEvents({
    required DateTime start,
    required DateTime end,
  }) async =>
      permission == CalendarPermissionResult.granted ? events : const [];
}

void main() {
  const bigScreen = Size(800, 1400);

  DateTime todayAt(int hour, int minute) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, hour, minute);
  }

  Widget build({required _FakeSource source}) {
    return ProviderScope(
      overrides: [
        eventsProvider.overrideWith((_) async => const []),
        tasksProvider.overrideWith((_) async => const []),
        deviceCalendarSourceProvider.overrideWithValue(source),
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

  testWidgets('지원 플랫폼 → "기기 캘린더 표시" 토글 노출', (tester) async {
    await sized(tester, build(source: _FakeSource()));
    expect(find.text('기기 캘린더 표시'), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
  });

  testWidgets('미지원(웹) → 토글 숨김', (tester) async {
    await sized(tester, build(source: _FakeSource(supported: false)));
    expect(find.text('기기 캘린더 표시'), findsNothing);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('토글 ON + 권한 허가 → 기기 이벤트가 선택일 리스트에 합산', (tester) async {
    final source = _FakeSource(
      events: [
        LocalCalendarEvent(
          title: '기기 회의',
          start: todayAt(14, 0),
          calendarName: '개인',
        ),
      ],
    );
    await sized(tester, build(source: source));

    expect(find.text('기기 회의'), findsNothing); // 토글 OFF면 안 보임
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.text('기기 회의'), findsOneWidget);
    expect(find.textContaining('14:00'), findsOneWidget);
  });

  testWidgets('권한 거부 → graceful(토글 OFF 유지, 스낵바 안내)', (tester) async {
    final source = _FakeSource(permission: CalendarPermissionResult.denied);
    await sized(tester, build(source: source));

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    // 토글은 다시 OFF.
    final sw = tester.widget<Switch>(find.byType(Switch));
    expect(sw.value, isFalse);
    expect(find.text('권한 거부됨'), findsOneWidget);
    expect(find.textContaining('Famulus 일정만'), findsOneWidget);
  });

  testWidgets('종일 이벤트 → "종일" 라벨 표시', (tester) async {
    final source = _FakeSource(
      events: [
        LocalCalendarEvent(
          title: '휴가',
          start: todayAt(0, 0),
          allDay: true,
        ),
      ],
    );
    await sized(tester, build(source: source));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.text('휴가'), findsOneWidget);
    expect(find.textContaining('종일'), findsOneWidget);
  });
}
