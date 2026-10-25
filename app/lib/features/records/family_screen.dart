import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/error_retry.dart';
import 'records_providers.dart';

/// 가족/가계도 조회 + 다가오는 생일. 시각 트리는 가계도 보기(네이티브 트리).
class FamilyScreen extends ConsumerWidget {
  const FamilyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tree = ref.watch(familyTreeProvider);
    final birthdays = ref.watch(upcomingBirthdaysProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.familyTitle),
        actions: [
          IconButton(
            tooltip: context.l10n.familyTreeViewTooltip,
            icon: const Icon(Icons.account_tree),
            onPressed: () => context.push('/records/family'),
          ),
        ],
      ),
      body: tree.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorRetry(
          message: context.l10n.familyLoadFailed(e.toString()),
          onRetry: () => ref.invalidate(familyTreeProvider),
        ),
        data: (data) {
          final members = [
            for (final m in data['members'] as List) (m as Map).cast<String, dynamic>()
          ];
          if (members.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.l10n.familyEmpty,
                    textAlign: TextAlign.center),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              // 다가오는 생일 (음력은 서버가 양력 환산)
              birthdays.maybeWhen(
                data: (list) => _UpcomingBirthdays(list: list),
                orElse: () => const SizedBox.shrink(),
              ),
              Text(context.l10n.familyMemberCount(members.length),
                  style: Theme.of(context).textTheme.titleSmall),
              for (final m in members)
                ListTile(
                  leading: CircleAvatar(
                    child: Icon(m['gender'] == 'F'
                        ? Icons.face_3
                        : m['gender'] == 'M'
                            ? Icons.face
                            : Icons.person),
                  ),
                  title: Text(
                      '${m['name']}${m['is_self'] == true ? context.l10n.familySelfSuffix : ''}'),
                  subtitle: _memberSubtitle(context, m),
                  trailing: const Icon(Icons.cake_outlined, size: 18),
                  onTap: () => _editBirthday(context, ref, m),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget? _memberSubtitle(BuildContext context, Map<String, dynamic> m) {
    final cal = m['birth_calendar'] == 'lunar'
        ? context.l10n.familyLunar
        : context.l10n.familySolar;
    final bits = [
      if (m['birth_date'] != null)
        context.l10n.familyBirthdayWithCalendar(cal, m['birth_date'] as String),
      if (m['note'] != null) m['note'] as String,
    ];
    return bits.isEmpty
        ? Text(context.l10n.familyTapToAddBirthday)
        : Text(bits.join(' · '));
  }

  Future<void> _editBirthday(
      BuildContext context, WidgetRef ref, Map<String, dynamic> m) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _BirthdaySheet(member: m),
    );
    if (saved == true) {
      ref.invalidate(familyTreeProvider);
      ref.invalidate(upcomingBirthdaysProvider);
    }
  }
}

class _UpcomingBirthdays extends StatelessWidget {
  const _UpcomingBirthdays({required this.list});

  final List<Map<String, dynamic>> list;

  @override
  Widget build(BuildContext context) {
    if (list.isEmpty) return const SizedBox.shrink();
    final soon = list.take(3).toList();
    return Card(
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.familyUpcomingBirthdays,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final b in soon)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(_line(context, b)),
              ),
          ],
        ),
      ),
    );
  }

  String _line(BuildContext context, Map<String, dynamic> b) {
    final days = b['days_until'] as int;
    final when = days == 0
        ? context.l10n.familyBirthdayToday
        : context.l10n.familyBirthdayDday(days);
    final cal =
        b['birth_calendar'] == 'lunar' ? context.l10n.familyBirthdayLunarSuffix : '';
    final age =
        b['age'] != null ? context.l10n.familyBirthdayAge(b['age'] as int) : '';
    return '• ${b['name']} — ${b['next_date']}$cal · $when$age';
  }
}

/// 생일 설정 시트 — 날짜 + 양/음력 + 윤달. (등록은 채팅이 원칙이지만 생일은 UI 입력 허용)
class _BirthdaySheet extends ConsumerStatefulWidget {
  const _BirthdaySheet({required this.member});
  final Map<String, dynamic> member;

  @override
  ConsumerState<_BirthdaySheet> createState() => _BirthdaySheetState();
}

class _BirthdaySheetState extends ConsumerState<_BirthdaySheet> {
  late final TextEditingController _date =
      TextEditingController(text: widget.member['birth_date'] as String? ?? '');
  late String _calendar = (widget.member['birth_calendar'] as String?) ?? 'solar';
  late bool _leap = widget.member['lunar_leap'] == true;
  bool _saving = false;

  @override
  void dispose() {
    _date.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final m = widget.member;
    try {
      await ref.read(apiClientProvider).patch('/family/members/${m['id']}', {
        'name': m['name'],
        'gender': m['gender'],
        'birth_date': _date.text.trim().isEmpty ? null : _date.text.trim(),
        'birth_calendar': _calendar,
        'lunar_leap': _leap,
        'death_date': m['death_date'],
        'note': m['note'],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.familyBirthdaySaveFailed(e.toString()))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20, right: 20, top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.familyBirthdaySheetTitle(widget.member['name'] as String),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          TextField(
            controller: _date,
            keyboardType: TextInputType.datetime,
            decoration: InputDecoration(
              labelText: context.l10n.familyBirthdayLabel,
              hintText: context.l10n.familyBirthdayHint,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'solar', label: Text(context.l10n.familySolar)),
              ButtonSegment(value: 'lunar', label: Text(context.l10n.familyLunar)),
            ],
            selected: {_calendar},
            onSelectionChanged: (s) => setState(() => _calendar = s.first),
          ),
          if (_calendar == 'lunar')
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.familyLeapMonth),
              value: _leap,
              onChanged: (v) => setState(() => _leap = v ?? false),
            ),
          const SizedBox(height: 8),
          Text(context.l10n.familyLunarSaveHint,
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.l10n.commonSave),
            ),
          ),
        ],
      ),
    );
  }
}
