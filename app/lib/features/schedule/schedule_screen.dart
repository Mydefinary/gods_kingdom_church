import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/error_retry.dart';
import '../../l10n/app_localizations.dart';
import '../assistants/assistant_directory_screen.dart';
import '../billing/billing_screen.dart';
import '../chat/chat_providers.dart';
import 'schedule_providers.dart';

/// 할 일 · 일정 — 조회·간단 편집. 자연어 입력은 채팅(세바스찬)이 우선.
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key});

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  final _taskCtl = TextEditingController();
  bool _adding = false;

  @override
  void dispose() {
    _taskCtl.dispose();
    super.dispose();
  }

  Future<void> _addTask() async {
    final title = _taskCtl.text.trim();
    if (title.isEmpty) return;
    setState(() => _adding = true);
    try {
      await ref.read(apiClientProvider).post('/tasks', {'title': title});
      _taskCtl.clear();
      ref.invalidate(tasksProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.scheduleAddTaskFailed(e.toString()))));
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _toggle(Map<String, dynamic> t, bool done) async {
    await ref.read(apiClientProvider).patch('/tasks/${t['id']}', {'done': done});
    ref.invalidate(tasksProvider);
  }

  Future<void> _deleteTask(Map<String, dynamic> t) async {
    await ref.read(apiClientProvider).delete('/tasks/${t['id']}');
    ref.invalidate(tasksProvider);
  }

  /// 할 일을 '내일'로 연기 — 서버가 사용자 타임존 기준 +1일 계산.
  Future<void> _defer(Map<String, dynamic> t) async {
    try {
      await ref.read(apiClientProvider).post('/tasks/${t['id']}/defer', {});
      ref.invalidate(tasksProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.scheduleDeferFailed(e.toString()))));
      }
    }
  }

  /// 미완료/완료 한 건을 그리는 타일. 완료는 취소선 + 흐림.
  Widget _taskTile(Map<String, dynamic> t, AppLocalizations l10n) {
    final done = t['done'] == true;
    final titleStyle = done
        ? TextStyle(
            decoration: TextDecoration.lineThrough,
            color: Theme.of(context).disabledColor,
          )
        : null;
    final tile = CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: done,
      onChanged: (v) => _toggle(t, v ?? false),
      title: Text(t['title'] as String, style: titleStyle),
      subtitle: t['due_at'] != null
          ? Text(l10n.scheduleDue(formatLocalDateTime(t['due_at'] as String)))
          : null,
      // 미완료에만 '내일로 연기' 버튼 노출.
      secondary: done
          ? null
          : IconButton(
              tooltip: l10n.scheduleDeferTomorrow,
              icon: const Icon(Icons.update),
              onPressed: () => _defer(t),
            ),
    );
    final row = Dismissible(
      key: ValueKey(t['id']),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Theme.of(context).colorScheme.errorContainer,
        child: const Icon(Icons.delete_outline),
      ),
      onDismissed: (_) => _deleteTask(t),
      child: tile,
    );
    return done ? Opacity(opacity: 0.6, child: row) : row;
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(tasksProvider);
    final events = ref.watch(eventsProvider);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.scheduleTitle),
        actions: [
          // 직접 입력(수동 폼) — 보조 동선. 1차 동선은 FAB(일정 비서)로 옮겼다.
          IconButton(
            tooltip: l10n.scheduleManualEntryTooltip,
            icon: const Icon(Icons.edit_calendar),
            onPressed: () => _addEventDialog(context),
          ),
          IconButton(
            tooltip: l10n.scheduleCalendarTooltip,
            icon: const Icon(Icons.calendar_month),
            onPressed: () => context.push('/records/schedule/calendar'),
          ),
          IconButton(
            tooltip: l10n.scheduleStandingTooltip,
            icon: const Icon(Icons.alarm),
            onPressed: () => context.push('/records/schedule/standing'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _onAddEvent,
        icon: const Icon(Icons.event),
        label: Text(l10n.scheduleAddEvent),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // 할 일 빠른 추가
          Row(children: [
            Expanded(
              child: TextField(
                controller: _taskCtl,
                decoration: InputDecoration(
                  hintText: l10n.scheduleTaskHint,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _addTask(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _adding ? null : _addTask,
              icon: const Icon(Icons.add),
            ),
          ]),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(l10n.scheduleTasksLabel,
                  style: Theme.of(context).textTheme.titleSmall),
              const Spacer(),
              SegmentedButton<TaskView>(
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  ButtonSegment(
                      value: TaskView.today, label: Text(l10n.scheduleViewToday)),
                  ButtonSegment(
                      value: TaskView.week, label: Text(l10n.scheduleViewWeek)),
                ],
                selected: {ref.watch(taskViewProvider)},
                onSelectionChanged: (s) =>
                    ref.read(taskViewProvider.notifier).set(s.first),
              ),
            ],
          ),
          tasks.when(
            loading: () => const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
            error: (e, _) => ErrorRetry(
              message: l10n.scheduleLoadFailed(e.toString()),
              onRetry: () => ref.invalidate(tasksProvider),
            ),
            data: (list) {
              final pending = [for (final t in list) if (t['done'] != true) t];
              final completed = [for (final t in list) if (t['done'] == true) t];
              if (list.isEmpty) {
                return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(l10n.scheduleTasksEmpty));
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pending.isEmpty)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(l10n.scheduleTasksAllDone))
                  else
                    for (final t in pending) _taskTile(t, l10n),
                  if (completed.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(l10n.scheduleTasksDoneLabel(completed.length),
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: Theme.of(context).disabledColor)),
                    for (final t in completed) _taskTile(t, l10n),
                  ],
                ],
              );
            },
          ),
          const Divider(height: 32),
          Text(l10n.scheduleEventsLabel, style: Theme.of(context).textTheme.titleSmall),
          events.when(
            loading: () => const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
            error: (e, _) => ErrorRetry(
              message: l10n.scheduleLoadFailed(e.toString()),
              onRetry: () => ref.invalidate(eventsProvider),
            ),
            data: (list) => list.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(l10n.scheduleEventsEmpty))
                : Column(
                    children: [
                      for (final e in list)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event_note),
                          title: Text(e['title'] as String),
                          subtitle: Text([
                            formatLocalDateTime(e['next_at'] as String?),
                            if (e['location'] != null) e['location'] as String,
                            if (e['repeat'] != null && e['repeat'] != 'none') repeatLabel(l10n, e['repeat'] as String),
                          ].where((s) => s.isNotEmpty).join(' · ')),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await ref.read(apiClientProvider).delete('/events/${e['id']}');
                              ref.invalidate(eventsProvider);
                            },
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }

  /// FAB 1차 동선 — 자연어 일정 비서로 라우팅(무료 요금제 게이트 포함).
  ///
  /// 흐름:
  ///  1) 구독 조회 → 무료(게이트)면 /billing으로 보내고 안내. 비서 안 엶.
  ///  2) 유료면 schedule 비서를 찾아 대화(get-or-create) 후 /chat/:id 진입.
  ///  3) 비서 미발견·생성 실패 등은 /assistants 디렉터리로 폴백(안내 스낵바).
  ///  4) 구독 조회 실패 시 사용자를 막지 않도록 수동 폼으로 폴백.
  Future<void> _onAddEvent() async {
    final l10n = context.l10n;

    // 1) 구독 게이트 판정 — 키 누락에 견고하게.
    Map<String, dynamic> sub;
    try {
      sub = await ref.read(subscriptionProvider.future);
    } catch (_) {
      // 구독 조회 실패: 사용자를 막지 말고 수동 폼으로.
      if (!mounted) return;
      _addEventDialog(context);
      return;
    }
    if (!mounted) return;

    final maxAssistants = (sub['max_assistants'] as num?)?.toInt() ?? 0;
    final plan = (sub['canonical_plan'] ?? sub['plan'] ?? '').toString().toLowerCase();
    final gated = maxAssistants <= 0 || plan == 'free';

    if (gated) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.scheduleAssistantGated)));
      context.push('/billing');
      return;
    }

    // 2) schedule 비서 해석 → 대화 get-or-create.
    try {
      final assistants = await ref.read(assistantsProvider.future);
      if (!mounted) return;
      Map<String, dynamic>? schedule;
      for (final a in assistants) {
        if (a['key'] == 'schedule') {
          schedule = a;
          break;
        }
      }
      if (schedule == null) {
        // 3) 비서 미발견 → 디렉터리로 폴백(활성화 유도).
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(l10n.scheduleAssistantOpenFailed(l10n.assistantDirCannotOpen))));
        context.push('/assistants');
        return;
      }

      String? convId = schedule['conversation_id'] as String?;
      convId ??= (await ref
              .read(apiClientProvider)
              .post('/assistants/${schedule['key']}/conversation', {}))['conversation_id']
          as String?;
      if (!mounted) return;
      if (convId == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(l10n.scheduleAssistantOpenFailed(l10n.assistantDirCannotOpen))));
        context.push('/assistants');
        return;
      }
      // 새로 생겼을 수 있으니 대화 목록 새로고침.
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      context.push('/chat/$convId', extra: schedule['name'] as String?);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.scheduleAssistantOpenFailed(e.toString()))));
      context.push('/assistants');
    }
  }

  Future<void> _addEventDialog(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => const _EventDialog(),
    );
    if (result == true) ref.invalidate(eventsProvider);
  }
}

class _EventDialog extends ConsumerStatefulWidget {
  const _EventDialog();

  @override
  ConsumerState<_EventDialog> createState() => _EventDialogState();
}

class _EventDialogState extends ConsumerState<_EventDialog> {
  final _title = TextEditingController();
  final _location = TextEditingController();
  DateTime _date = DateTime.now();
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  String _repeat = 'none';
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final local = DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
    try {
      await ref.read(apiClientProvider).post('/events', {
        'title': _title.text.trim(),
        'start_at': local.toUtc().toIso8601String(),
        'location': _location.text.trim().isEmpty ? null : _location.text.trim(),
        'repeat': _repeat,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.scheduleSaveFailed(e.toString()))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.scheduleAddEvent),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              decoration: InputDecoration(
                  labelText: l10n.scheduleEventTitleLabel,
                  border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: Text(l10n.scheduleEventDate(_date.month, _date.day)),
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: _date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                    );
                    if (d != null) setState(() => _date = d);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.access_time, size: 18),
                  label: Text(_time.format(context)),
                  onPressed: () async {
                    final t = await showTimePicker(context: context, initialTime: _time);
                    if (t != null) setState(() => _time = t);
                  },
                ),
              ),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: _location,
              decoration: InputDecoration(
                  labelText: l10n.scheduleEventLocationLabel,
                  border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _repeat,
              decoration: InputDecoration(
                  labelText: l10n.scheduleEventRepeatLabel,
                  border: const OutlineInputBorder()),
              items: [
                DropdownMenuItem(value: 'none', child: Text(l10n.repeatNone)),
                DropdownMenuItem(value: 'daily', child: Text(l10n.repeatDaily)),
                DropdownMenuItem(value: 'weekly', child: Text(l10n.repeatWeekly)),
                DropdownMenuItem(value: 'monthly', child: Text(l10n.repeatMonthly)),
                DropdownMenuItem(value: 'yearly', child: Text(l10n.repeatYearly)),
              ],
              onChanged: (v) => setState(() => _repeat = v ?? 'none'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(l10n.commonSave),
        ),
      ],
    );
  }
}
