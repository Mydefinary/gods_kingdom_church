import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../l10n/app_localizations.dart';
import '../assistants/assistant_directory_screen.dart';
import 'schedule_providers.dart';

/// 정기 업무(Standing Tasks) — 비서가 매일/매주/매월 정해진 시각에 자동 실행하는 지시.
final standingTasksProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/standing-tasks');
  return [for (final t in res['tasks'] as List) (t as Map).cast<String, dynamic>()];
});

String _scheduleLabel(AppLocalizations l10n, Map<String, dynamic> t) {
  final at = t['at_time'] as String? ?? '';
  switch (t['schedule_kind']) {
    case 'weekly':
      final w = t['weekday'] as int?;
      return l10n.standingTasksScheduleWeekly(weekdayLabel(l10n, w), at);
    case 'monthly':
      return l10n.standingTasksScheduleMonthly(
          (t['day_of_month'] ?? '?').toString(), at);
    default:
      return l10n.standingTasksScheduleDaily(at);
  }
}

class StandingTasksScreen extends ConsumerWidget {
  const StandingTasksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(standingTasksProvider);
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.standingTasksTitle)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_alarm),
        label: Text(l10n.standingTasksAdd),
        onPressed: () => _addDialog(context, ref),
      ),
      body: tasks.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(l10n.standingTasksLoadFailed(e.toString()),
                textAlign: TextAlign.center)),
        data: (list) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text(
                l10n.standingTasksHint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.standingTasksEmpty, textAlign: TextAlign.center),
              )
            else
              for (final t in list)
                Card(
                  child: ListTile(
                    leading: Icon(t['active'] == true ? Icons.alarm_on : Icons.alarm_off),
                    title: Text(t['instruction'] as String? ?? ''),
                    subtitle: Text(
                        '${_scheduleLabel(l10n, t)} · ${t['assistant_key'] ?? 'main'}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Switch(
                        value: t['active'] == true,
                        onChanged: (v) async {
                          await ref
                              .read(apiClientProvider)
                              .patch('/standing-tasks/${t['id']}', {'active': v});
                          ref.invalidate(standingTasksProvider);
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await ref
                              .read(apiClientProvider)
                              .delete('/standing-tasks/${t['id']}');
                          ref.invalidate(standingTasksProvider);
                        },
                      ),
                    ]),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _addDialog(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => const _StandingTaskDialog(),
    );
    if (result == true) ref.invalidate(standingTasksProvider);
  }
}

class _StandingTaskDialog extends ConsumerStatefulWidget {
  const _StandingTaskDialog();

  @override
  ConsumerState<_StandingTaskDialog> createState() => _StandingTaskDialogState();
}

class _StandingTaskDialogState extends ConsumerState<_StandingTaskDialog> {
  final _instruction = TextEditingController();
  String _kind = 'daily';
  int _weekday = 0;
  int _dayOfMonth = 1;
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  String _assistantKey = 'schedule';
  bool _saving = false;

  @override
  void dispose() {
    _instruction.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_instruction.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final at = '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';
    final body = <String, dynamic>{
      'assistant_key': _assistantKey,
      'instruction': _instruction.text.trim(),
      'schedule_kind': _kind,
      'at_time': at,
      if (_kind == 'weekly') 'weekday': _weekday,
      if (_kind == 'monthly') 'day_of_month': _dayOfMonth,
    };
    try {
      await ref.read(apiClientProvider).post('/standing-tasks', body);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.standingTasksSaveFailed(e.toString()))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final assistants = ref.watch(assistantsProvider);
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.standingTasksAdd),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _instruction,
              minLines: 2,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: l10n.standingTasksInstructionLabel,
                hintText: l10n.standingTasksInstructionHint,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            assistants.maybeWhen(
              data: (list) {
                final modules = [for (final a in list) a];
                return DropdownButtonFormField<String>(
                  initialValue:
                      modules.any((a) => a['key'] == _assistantKey) ? _assistantKey : null,
                  decoration: InputDecoration(
                      labelText: l10n.standingTasksAssistantLabel,
                      border: const OutlineInputBorder()),
                  items: [
                    for (final a in modules)
                      DropdownMenuItem(
                          value: a['key'] as String,
                          child: Text(a['name'] as String? ?? l10n.standingTasksAssistantLabel)),
                  ],
                  onChanged: (v) => setState(() => _assistantKey = v ?? 'schedule'),
                );
              },
              orElse: () => const SizedBox.shrink(),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'daily', label: Text(l10n.repeatDaily)),
                ButtonSegment(value: 'weekly', label: Text(l10n.repeatWeekly)),
                ButtonSegment(value: 'monthly', label: Text(l10n.repeatMonthly)),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            if (_kind == 'weekly')
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  spacing: 4,
                  children: [
                    for (var i = 0; i < 7; i++)
                      ChoiceChip(
                        label: Text(weekdayLabel(l10n, i)),
                        selected: _weekday == i,
                        onSelected: (_) => setState(() => _weekday = i),
                      ),
                  ],
                ),
              ),
            if (_kind == 'monthly')
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(children: [
                  Text(l10n.standingTasksMonthlyPrefix),
                  DropdownButton<int>(
                    value: _dayOfMonth,
                    items: [for (var d = 1; d <= 31; d++) DropdownMenuItem(value: d, child: Text('$d'))],
                    onChanged: (v) => setState(() => _dayOfMonth = v ?? 1),
                  ),
                  Text(l10n.standingTasksMonthlySuffix),
                ]),
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.access_time, size: 18),
              label: Text(l10n.standingTasksTimeLabel(_time.format(context))),
              onPressed: () async {
                final t = await showTimePicker(context: context, initialTime: _time);
                if (t != null) setState(() => _time = t);
              },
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
