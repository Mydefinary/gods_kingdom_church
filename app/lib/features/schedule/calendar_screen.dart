import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/theme/krds_theme.dart';
import 'device_calendar_source.dart';
import 'schedule_providers.dart';

/// ko_KR 날짜 심볼 1회 초기화 — table_calendar의 locale 포맷이 의존.
/// 앱 전역 localizations를 추가하지 않고 캘린더 진입 시에만 준비한다.
bool _localeReady = false;

/// 인앱 캘린더 — 기존 일정(events)을 월/주 보기로 시각화한다(BL-25).
/// 외부 캘린더 연동(OAuth)은 범위 밖. 데이터는 eventsProvider 재사용.
/// 추가로 "기기 캘린더 표시" 토글(BL-24 로컬)을 켜면 기기 로컬 캘린더의
/// 일정도 다른 색으로 합산 표시한다(읽기 전용).
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  /// 시·분을 버린 '날짜만' 키. 마커·선택 비교를 일 단위로 맞춘다.
  static DateTime _dayKey(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  /// 세바스찬 자체 일정 색(마커·범례) — KRDS primary.
  static const Color _selfColor = Krds.primary;

  /// 기기 로컬 캘린더 색 — 자체 일정과 시각적으로 구분.
  static const Color _deviceColor = Color(0xFF2E7D32); // green 800

  /// 할 일(task) 색 — 자체/기기와 또 구분되는 주황(KRDS warning).
  static const Color _taskColor = Krds.warning;

  CalendarFormat _format = CalendarFormat.month;
  late DateTime _focusedDay;
  late DateTime _selectedDay;

  /// 기기 캘린더 표시 토글(기본 OFF). 켜면 권한 요청.
  bool _showDevice = false;

  /// 기기 캘린더 권한이 거부되어 합산하지 못한 상태(안내 표시용).
  bool _devicePermissionDenied = false;

  /// 로컬에서 불러온 이벤트(날짜→목록). 토글 OFF면 비어 있다.
  Map<DateTime, List<LocalCalendarEvent>> _deviceByDay = const {};

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _focusedDay = now;
    _selectedDay = _dayKey(now);
    if (!_localeReady) {
      _localeReady = true;
      initializeDateFormatting('ko_KR');
    }
  }

  /// 이벤트 목록을 '날짜 → 이벤트들' 맵으로. next_at(로컬)의 날짜로 그룹.
  Map<DateTime, List<Map<String, dynamic>>> _groupByDay(
      List<Map<String, dynamic>> events) {
    final map = <DateTime, List<Map<String, dynamic>>>{};
    for (final e in events) {
      final iso = e['next_at'] as String?;
      if (iso == null) continue;
      final local = DateTime.parse(iso).toLocal();
      final key = _dayKey(local);
      (map[key] ??= []).add(e);
    }
    // 같은 날 안에서는 시간 오름차순.
    for (final list in map.values) {
      list.sort((a, b) => (a['next_at'] as String).compareTo(b['next_at'] as String));
    }
    return map;
  }

  /// 로컬 이벤트를 '날짜 → 목록'으로 그룹(시작 시각 기준).
  Map<DateTime, List<LocalCalendarEvent>> _groupLocalByDay(
      List<LocalCalendarEvent> events) {
    final map = <DateTime, List<LocalCalendarEvent>>{};
    for (final e in events) {
      final key = _dayKey(e.start.toLocal());
      (map[key] ??= []).add(e);
    }
    for (final list in map.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }
    return map;
  }

  /// 할 일 목록을 '날짜 → 목록'으로 그룹. due_at(로컬)의 날짜로 그룹,
  /// due_at이 없는 항목은 캘린더에 표시할 수 없으므로 제외.
  Map<DateTime, List<Map<String, dynamic>>> _groupTasksByDay(
      List<Map<String, dynamic>> tasks) {
    final map = <DateTime, List<Map<String, dynamic>>>{};
    for (final t in tasks) {
      final iso = t['due_at'] as String?;
      if (iso == null) continue;
      final local = DateTime.parse(iso).toLocal();
      final key = _dayKey(local);
      (map[key] ??= []).add(t);
    }
    // 같은 날 안에서는 due_at 오름차순.
    for (final list in map.values) {
      list.sort((a, b) => (a['due_at'] as String).compareTo(b['due_at'] as String));
    }
    return map;
  }

  /// 토글 변경 핸들러. ON이면 권한 요청 후 ±60일 범위 로컬 이벤트 적재.
  Future<void> _onToggleDevice(bool value) async {
    if (!value) {
      setState(() {
        _showDevice = false;
        _devicePermissionDenied = false;
        _deviceByDay = const {};
      });
      return;
    }

    final source = ref.read(deviceCalendarSourceProvider);
    final result = await source.requestPermission();
    if (!mounted) return;

    if (result != CalendarPermissionResult.granted) {
      setState(() {
        _showDevice = false;
        _devicePermissionDenied = result == CalendarPermissionResult.denied;
        _deviceByDay = const {};
      });
      if (result == CalendarPermissionResult.denied) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.calendarPermissionSnack),
          ),
        );
      }
      return;
    }

    final now = DateTime.now();
    final events = await source.fetchEvents(
      start: now.subtract(const Duration(days: 60)),
      end: now.add(const Duration(days: 60)),
    );
    if (!mounted) return;
    setState(() {
      _showDevice = true;
      _devicePermissionDenied = false;
      _deviceByDay = _groupLocalByDay(events);
    });
  }

  @override
  Widget build(BuildContext context) {
    final eventsAsync = ref.watch(eventsProvider);
    final source = ref.watch(deviceCalendarSourceProvider);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.calendarTitle)),
      body: eventsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(context.l10n.calendarLoadFailed(e.toString()),
                textAlign: TextAlign.center),
          ),
        ),
        data: (events) => _buildCalendar(context, events, source),
      ),
    );
  }

  Widget _buildCalendar(
    BuildContext context,
    List<Map<String, dynamic>> events,
    DeviceCalendarSource source,
  ) {
    // 할 일(due_at 있는 것)도 캘린더에 합산. 서버 호출 실패해도 빈 목록으로
    // 안전하게 처리(절대 throw하지 않음).
    final tasks = ref.watch(tasksProvider).maybeWhen(
          data: (list) => list,
          orElse: () => const <Map<String, dynamic>>[],
        );

    final byDay = _groupByDay(events);
    final tasksByDay = _groupTasksByDay(tasks);
    List<Map<String, dynamic>> eventsOf(DateTime day) => byDay[_dayKey(day)] ?? const [];
    List<LocalCalendarEvent> deviceOf(DateTime day) =>
        _showDevice ? (_deviceByDay[_dayKey(day)] ?? const []) : const [];
    List<Map<String, dynamic>> tasksOf(DateTime day) =>
        tasksByDay[_dayKey(day)] ?? const [];

    // 마커 로더: 자체/기기/할 일을 합쳐 _DayMarker 토큰 리스트로 반환.
    List<_DayMarker> markersOf(DateTime day) => [
          for (var i = 0; i < eventsOf(day).length; i++) const _DayMarker.self(),
          for (var i = 0; i < deviceOf(day).length; i++) const _DayMarker.device(),
          for (var i = 0; i < tasksOf(day).length; i++) const _DayMarker.task(),
        ];

    final selected = eventsOf(_selectedDay);
    final selectedDevice = deviceOf(_selectedDay);
    final selectedTasks = tasksOf(_selectedDay);
    final scheme = Theme.of(context).colorScheme;

    // 웹/미지원 플랫폼이면 기기 토글 숨김.
    final showToggle = source.isSupported && !kIsWeb;

    return Column(
      children: [
        if (showToggle) _deviceToggle(context),
        _formatToggle(context),
        _legend(context, showDevice: showToggle),
        TableCalendar<_DayMarker>(
          locale: 'ko_KR',
          firstDay: DateTime.utc(2020, 1, 1),
          lastDay: DateTime.utc(2100, 12, 31),
          focusedDay: _focusedDay,
          calendarFormat: _format,
          availableCalendarFormats: {
            CalendarFormat.month: context.l10n.calendarFormatMonth,
            CalendarFormat.twoWeeks: context.l10n.calendarFormatTwoWeeks,
            CalendarFormat.week: context.l10n.calendarFormatWeek,
          },
          selectedDayPredicate: (day) => isSameDay(_selectedDay, day),
          eventLoader: markersOf,
          startingDayOfWeek: StartingDayOfWeek.sunday,
          onDaySelected: (selectedDay, focusedDay) {
            setState(() {
              _selectedDay = _dayKey(selectedDay);
              _focusedDay = focusedDay;
            });
          },
          onFormatChanged: (format) => setState(() => _format = format),
          onPageChanged: (focusedDay) => _focusedDay = focusedDay,
          calendarStyle: CalendarStyle(
            todayDecoration: BoxDecoration(
              color: Krds.primarySubtle,
              shape: BoxShape.circle,
            ),
            todayTextStyle: const TextStyle(color: Krds.primaryDeep, fontWeight: FontWeight.w700),
            selectedDecoration: const BoxDecoration(
              color: Krds.primary,
              shape: BoxShape.circle,
            ),
            selectedTextStyle: const TextStyle(color: Krds.white, fontWeight: FontWeight.w700),
            markersMaxCount: 4,
            outsideDaysVisible: false,
          ),
          calendarBuilders: CalendarBuilders<_DayMarker>(
            // 자체/기기 마커를 색으로 구분해 직접 그린다.
            markerBuilder: (context, day, markers) {
              if (markers.isEmpty) return null;
              return Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final m in markers.take(4))
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 0.5),
                        decoration: BoxDecoration(
                          color: m.isTask
                              ? _taskColor
                              : (m.isDevice ? _deviceColor : _selfColor),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          headerStyle: HeaderStyle(
            titleCentered: true,
            formatButtonVisible: false,
            formatButtonDecoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(Krds.rButton),
            ),
            formatButtonTextStyle: TextStyle(color: scheme.onSurface),
            titleTextStyle: Theme.of(context).textTheme.titleMedium ?? const TextStyle(),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _DayEventList(
            day: _selectedDay,
            events: selected,
            deviceEvents: selectedDevice,
            tasks: selectedTasks,
          ),
        ),
      ],
    );
  }

  /// 기기 캘린더 표시 토글(지원 플랫폼에서만 노출).
  Widget _deviceToggle(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(context.l10n.calendarShowDevice),
          ),
          Switch(value: _showDevice, onChanged: _onToggleDevice),
        ],
      ),
    );
  }

  /// 월/2주/주 보기 토글(table_calendar 내장 버튼 대신 명시적 노출).
  Widget _formatToggle(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<CalendarFormat>(
          segments: [
            ButtonSegment(
              value: CalendarFormat.month,
              label: Text(context.l10n.calendarFormatMonth),
            ),
            ButtonSegment(
              value: CalendarFormat.twoWeeks,
              label: Text(context.l10n.calendarFormatTwoWeeks),
            ),
            ButtonSegment(
              value: CalendarFormat.week,
              label: Text(context.l10n.calendarFormatWeek),
            ),
          ],
          selected: {_format},
          onSelectionChanged: (s) => setState(() => _format = s.first),
        ),
      ),
    );
  }

  /// 범례(색상으로 자체/할 일/기기 구분). 기기 토글이 숨겨진 플랫폼에서도
  /// 자체·할 일 범례는 항상 보이도록 독립 렌더한다.
  Widget _legend(BuildContext context, {required bool showDevice}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Row(
        children: [
          _LegendDot(color: _selfColor, label: context.l10n.calendarLegendSelf),
          const SizedBox(width: 16),
          _LegendDot(color: _taskColor, label: context.l10n.calendarLegendTask),
          if (showDevice) ...[
            const SizedBox(width: 16),
            _LegendDot(color: _deviceColor, label: context.l10n.calendarLegendDevice),
          ],
          if (_devicePermissionDenied) ...[
            const SizedBox(width: 16),
            Flexible(
              child: Text(
                context.l10n.calendarPermissionDenied,
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 마커 1개의 출처 구분 토큰(eventLoader 반환 타입).
/// 자체(self)/기기(device)/할 일(task) 셋 중 하나 — 상호 배타.
class _DayMarker {
  const _DayMarker.self()
      : isDevice = false,
        isTask = false;
  const _DayMarker.device()
      : isDevice = true,
        isTask = false;
  const _DayMarker.task()
      : isDevice = false,
        isTask = true;
  final bool isDevice;
  final bool isTask;
}

/// 범례 점 + 라벨.
class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// 선택한 날의 일정 리스트. 세바스찬 일정 + 기기 일정(있으면)을 구분 표시.
class _DayEventList extends StatelessWidget {
  const _DayEventList({
    required this.day,
    required this.events,
    this.deviceEvents = const [],
    this.tasks = const [],
  });

  final DateTime day;
  final List<Map<String, dynamic>> events;
  final List<LocalCalendarEvent> deviceEvents;
  final List<Map<String, dynamic>> tasks;

  @override
  Widget build(BuildContext context) {
    final header = context.l10n.scheduleEventDate(day.month, day.day);
    final total = events.length + deviceEvents.length + tasks.length;
    if (total == 0) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(header, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 16),
          Center(
            child: Text(
              context.l10n.calendarDayEmpty,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Text(context.l10n.calendarDayHeader(header, total),
              style: Theme.of(context).textTheme.titleSmall),
        ),
        for (final e in events) _EventTile(event: e),
        for (final t in tasks) _TaskTile(task: t),
        for (final e in deviceEvents) _DeviceEventTile(event: e),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event});

  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final iso = event['next_at'] as String?;
    final time = iso != null ? _hhmm(iso) : '';
    final location = event['location'] as String?;
    final repeat = event['repeat'] as String?;
    final subtitleParts = <String>[
      if (time.isNotEmpty) time,
      if (location != null && location.isNotEmpty) location,
      if (repeat != null && repeat != 'none') repeatLabel(context.l10n, repeat),
    ];

    return Card(
      child: ListTile(
        leading: const Icon(Icons.event_note),
        title: Text(event['title'] as String? ?? context.l10n.calendarNoTitle),
        subtitle: subtitleParts.isEmpty ? null : Text(subtitleParts.join(' · ')),
        onTap: () => _showDetail(context),
      ),
    );
  }

  void _showDetail(BuildContext context) {
    final iso = event['next_at'] as String?;
    final location = event['location'] as String?;
    final repeat = event['repeat'] as String?;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(event['title'] as String? ?? context.l10n.calendarEventFallbackTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (iso != null) _detailRow(Icons.access_time, formatLocalDateTime(iso)),
            if (location != null && location.isNotEmpty)
              _detailRow(Icons.place_outlined, location),
            if (repeat != null && repeat != 'none')
              _detailRow(Icons.repeat, repeatLabel(context.l10n, repeat)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.calendarClose)),
        ],
      ),
    );
  }

  Widget _detailRow(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Flexible(child: Text(text)),
        ]),
      );

  /// ISO(UTC) → 로컬 'HH:mm'.
  static String _hhmm(String iso) {
    final d = DateTime.parse(iso).toLocal();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.hour)}:${p(d.minute)}';
  }
}

/// 기기 로컬 캘린더 일정 타일. 자체 일정과 색(아이콘 색)으로 구분, 읽기 전용.
class _DeviceEventTile extends StatelessWidget {
  const _DeviceEventTile({required this.event});

  final LocalCalendarEvent event;

  static const Color _deviceColor = Color(0xFF2E7D32);

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (event.allDay) context.l10n.calendarAllDay else _hhmm(event.start),
      if (event.location != null && event.location!.isNotEmpty) event.location!,
      if (event.calendarName != null && event.calendarName!.isNotEmpty)
        event.calendarName!,
    ];

    return Card(
      child: ListTile(
        leading: const Icon(Icons.smartphone, color: _deviceColor),
        title: Text(event.title.isEmpty
            ? context.l10n.calendarUntitledEvent
            : event.title),
        subtitle: subtitleParts.isEmpty ? null : Text(subtitleParts.join(' · ')),
      ),
    );
  }

  static String _hhmm(DateTime d) {
    final l = d.toLocal();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(l.hour)}:${p(l.minute)}';
  }
}

/// 할 일 타일. 체크박스 탭으로 done 토글(서버 PATCH 후 tasksProvider 무효화).
/// 완료된 항목은 제외하지 않고 취소선으로 시각 구분한다.
class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});

  final Map<String, dynamic> task;

  static const Color _taskColor = Krds.warning;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final done = task['done'] == true;
    final iso = task['due_at'] as String?;
    final time = iso != null ? _hhmm(iso) : '';

    return Card(
      child: ListTile(
        leading: IconButton(
          icon: Icon(
            done ? Icons.check_box : Icons.check_box_outline_blank,
            color: done ? _taskColor : null,
          ),
          onPressed: () async {
            await ref
                .read(apiClientProvider)
                .patch('/tasks/${task['id']}', {'done': !done});
            ref.invalidate(tasksProvider);
          },
        ),
        title: Text(
          task['title'] as String? ?? context.l10n.calendarNoTitle,
          style: done
              ? const TextStyle(decoration: TextDecoration.lineThrough)
              : null,
        ),
        subtitle: time.isEmpty ? null : Text(time),
      ),
    );
  }

  /// ISO(UTC) → 로컬 'HH:mm'.
  static String _hhmm(String iso) {
    final d = DateTime.parse(iso).toLocal();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.hour)}:${p(d.minute)}';
  }
}
