import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../l10n/app_localizations.dart';

/// 할 일 뷰 — 오늘(today) 또는 이번 주(week, 오늘~+7일).
enum TaskView { today, week }

/// 현재 선택된 할 일 뷰. 기본값은 '오늘'. (Riverpod 3 Notifier 패턴)
class TaskViewNotifier extends Notifier<TaskView> {
  @override
  TaskView build() => TaskView.today;

  void set(TaskView v) => state = v;
}

final taskViewProvider =
    NotifierProvider<TaskViewNotifier, TaskView>(TaskViewNotifier.new);

/// 기본 비서 — 할 일/일정. 서버는 UTC 저장, 표시는 toLocal().
///
/// 완료 항목도 함께 받아(`include_done=true`) 완료 섹션에 표시한다.
/// 뷰(오늘/주간)는 서버가 사용자 타임존 기준으로 필터링(overdue 이월 포함).
final tasksProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final view = ref.watch(taskViewProvider);
  final viewParam = view == TaskView.week ? 'week' : 'today';
  final res = await ref.read(apiClientProvider).get(
    '/tasks',
    query: {'view': viewParam, 'include_done': 'true'},
  );
  return [for (final t in res['tasks'] as List) (t as Map).cast<String, dynamic>()];
});

final eventsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/events?within_days=60');
  return [for (final e in res['events'] as List) (e as Map).cast<String, dynamic>()];
});

/// 두 자리 0 패딩. 로캘 의존 없이 간단 포맷.
String _pad2(int n) => n.toString().padLeft(2, '0');

/// ISO(UTC) → 로컬 'M월 d일 HH:mm' (오늘이면 'HH:mm').
String formatLocalDateTime(String? iso, {bool dateOnly = false}) {
  if (iso == null) return '';
  final d = DateTime.parse(iso).toLocal();
  final now = DateTime.now();
  final sameDay = d.year == now.year && d.month == now.month && d.day == now.day;
  if (dateOnly) return '${d.month}월 ${d.day}일';
  if (sameDay) return '${_pad2(d.hour)}:${_pad2(d.minute)}';
  return '${d.month}월 ${d.day}일 ${_pad2(d.hour)}:${_pad2(d.minute)}';
}

bool isToday(String? iso) {
  if (iso == null) return false;
  final d = DateTime.parse(iso).toLocal();
  final now = DateTime.now();
  return d.year == now.year && d.month == now.month && d.day == now.day;
}

/// 반복 코드(daily/weekly/monthly/yearly) → 현지화 라벨. schedule/calendar 공용.
String repeatLabel(AppLocalizations l10n, String r) {
  switch (r) {
    case 'daily':
      return l10n.repeatDaily;
    case 'weekly':
      return l10n.repeatWeekly;
    case 'monthly':
      return l10n.repeatMonthly;
    case 'yearly':
      return l10n.repeatYearly;
    default:
      return '';
  }
}

/// 요일 인덱스(0=월 … 6=일) → 현지화 약칭. 범위 밖이면 '?'.
String weekdayLabel(AppLocalizations l10n, int? w) {
  switch (w) {
    case 0:
      return l10n.weekdayMon;
    case 1:
      return l10n.weekdayTue;
    case 2:
      return l10n.weekdayWed;
    case 3:
      return l10n.weekdayThu;
    case 4:
      return l10n.weekdayFri;
    case 5:
      return l10n.weekdaySat;
    case 6:
      return l10n.weekdaySun;
    default:
      return '?';
  }
}
