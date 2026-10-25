import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/models/models.dart';
import '../../core/widgets/avatar.dart';
import '../chat/chat_providers.dart';
import '../records/records_providers.dart';
import '../schedule/schedule_providers.dart';

/// 홈 대시보드 — 사용자가 위젯을 켜고/끄고 순서를 바꿀 수 있는 첫 화면(B안).
/// 구성은 /me.home_layout 에 저장돼 기기 간 동기화된다.

const _defaultLayout = <Map<String, dynamic>>[
  {'key': 'agenda', 'enabled': true},
  {'key': 'calendar', 'enabled': true},
  {'key': 'birthdays', 'enabled': true},
  {'key': 'medications', 'enabled': true},
  {'key': 'maintenance', 'enabled': true},
  {'key': 'quick_chat', 'enabled': true},
  {'key': 'recent_chats', 'enabled': true},
];

/// 위젯 키 → 표시 제목(로케일별). const 맵을 쓰면 l10n에 접근할 수 없어
/// build 시점에 context로 해석하는 헬퍼로 대체한다(레이아웃 불변).
String _title(BuildContext context, String key) {
  switch (key) {
    case 'agenda':
      return context.l10n.homeWidgetAgenda;
    case 'calendar':
      return context.l10n.homeWidgetCalendar;
    case 'birthdays':
      return context.l10n.homeWidgetBirthdays;
    case 'medications':
      return context.l10n.homeWidgetMedications;
    case 'maintenance':
      return context.l10n.homeWidgetMaintenance;
    case 'quick_chat':
      return context.l10n.homeWidgetQuickChat;
    case 'recent_chats':
      return context.l10n.homeWidgetRecentChats;
    default:
      return key;
  }
}

class HomeDashboardScreen extends ConsumerStatefulWidget {
  const HomeDashboardScreen({super.key});

  @override
  ConsumerState<HomeDashboardScreen> createState() => _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends ConsumerState<HomeDashboardScreen> {
  List<Map<String, dynamic>>? _layout; // 편집 중 로컬 상태
  bool _editing = false;
  bool _saving = false;

  List<Map<String, dynamic>> _fromServer(Map<String, dynamic>? me) {
    final raw = me?['home_layout'];
    if (raw is List && raw.isNotEmpty) {
      final keys = {for (final w in _defaultLayout) w['key'] as String};
      final seen = <String>{};
      final out = <Map<String, dynamic>>[];
      for (final e in raw) {
        if (e is Map && keys.contains(e['key'])) {
          out.add({'key': e['key'], 'enabled': e['enabled'] != false});
          seen.add(e['key'] as String);
        }
      }
      // 새로 추가된 위젯은 뒤에 보강
      for (final w in _defaultLayout) {
        if (!seen.contains(w['key'])) out.add(Map.of(w));
      }
      return out;
    }
    return [for (final w in _defaultLayout) Map.of(w)];
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(apiClientProvider).patch('/me', {'home_layout': _layout});
      ref.invalidate(meProvider);
      if (mounted) setState(() => _editing = false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.commonSaveFailed('$e'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.navHome),
        actions: [
          if (_editing)
            TextButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.l10n.homeEditDone),
            )
          else
            TextButton.icon(
              icon: const Icon(Icons.tune),
              label: Text(context.l10n.homeEditButtonLabel),
              onPressed: () => setState(() {
                _layout = _fromServer(me.asData?.value);
                _editing = true;
              }),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(upcomingBirthdaysProvider);
          ref.invalidate(medicationsProvider);
          ref.invalidate(remindersProvider);
          await ref.read(conversationsProvider.notifier).refresh();
        },
        child: me.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [
            Padding(padding: const EdgeInsets.all(24), child: Text(context.l10n.homeLoadFailed('$e'))),
          ]),
          data: (d) {
            final layout = _editing ? _layout! : _fromServer(d);
            if (_editing) return _buildEditor();
            final enabled = layout.where((w) => w['enabled'] != false).toList();
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                for (final w in enabled) _widgetFor(w['key'] as String),
                const SizedBox(height: 8),
                Center(
                  child: Text(context.l10n.homeEditHint,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildEditor() {
    return ReorderableListView(
      padding: const EdgeInsets.all(12),
      onReorderItem: (oldI, newI) => setState(() {
        final item = _layout!.removeAt(oldI);
        _layout!.insert(newI, item);
      }),
      children: [
        for (final w in _layout!)
          Card(
            key: ValueKey(w['key']),
            child: SwitchListTile(
              secondary: const Icon(Icons.drag_handle),
              title: Text(_title(context, w['key'] as String)),
              value: w['enabled'] != false,
              onChanged: (v) => setState(() => w['enabled'] = v),
            ),
          ),
      ],
    );
  }

  Widget _widgetFor(String key) {
    switch (key) {
      case 'agenda':
        return const _AgendaCard();
      case 'calendar':
        return const _CalendarCard();
      case 'birthdays':
        return const _BirthdaysCard();
      case 'medications':
        return const _MedicationsCard();
      case 'maintenance':
        return const _MaintenanceCard();
      case 'quick_chat':
        return const _QuickChatCard();
      case 'recent_chats':
        return const _RecentChatsCard();
      default:
        return const SizedBox.shrink();
    }
  }
}

void _openConversation(BuildContext context, Conversation c) {
  context.push(
    '/chat/${c.id}',
    extra: c.title ??
        (c.isBotDm
            ? context.l10n.chatListBotNameAi
            : context.l10n.chatListConversation),
  );
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child, this.color});
  final String title;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class _AgendaCard extends ConsumerWidget {
  const _AgendaCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(tasksProvider);
    final events = ref.watch(eventsProvider);
    final todayEvents = events.maybeWhen(
      data: (list) => [for (final e in list) if (isToday(e['next_at'] as String?)) e],
      orElse: () => const <Map<String, dynamic>>[],
    );
    final openTasks = tasks.maybeWhen(
      data: (list) => [for (final t in list) if (t['done'] != true) t],
      orElse: () => const <Map<String, dynamic>>[],
    );

    return _SectionCard(
      title: _title(context, 'agenda'),
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (todayEvents.isEmpty && openTasks.isEmpty)
            Text(context.l10n.homeAgendaEmpty)
          else ...[
            for (final e in todayEvents.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('📍 ${formatLocalDateTime(e['next_at'] as String?)} ${e['title']}'),
              ),
            for (final t in openTasks.take(4))
              InkWell(
                onTap: () async {
                  await ref.read(apiClientProvider).patch('/tasks/${t['id']}', {'done': true});
                  ref.invalidate(tasksProvider);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    const Icon(Icons.radio_button_unchecked, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(t['title'] as String)),
                    if (t['due_at'] != null)
                      Text(formatLocalDateTime(t['due_at'] as String),
                          style: Theme.of(context).textTheme.bodySmall),
                  ]),
                ),
              ),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => context.push('/records/schedule'),
              child: Text(context.l10n.homeViewAll),
            ),
          ),
        ],
      ),
    );
  }
}

/// 캘린더 진입용 카드. _AgendaCard(오늘 일정·할 일 나열)와 역할을 분리해
/// 이번 주 요약 한 줄 + 캘린더 화면으로 가는 버튼만 둔다.
class _CalendarCard extends ConsumerWidget {
  const _CalendarCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final weekEnd = today.add(const Duration(days: 7));

    bool withinWeek(String? iso) {
      if (iso == null) return false;
      final d = DateTime.parse(iso).toLocal();
      final day = DateTime(d.year, d.month, d.day);
      return !day.isBefore(today) && !day.isAfter(weekEnd);
    }

    final events = ref.watch(eventsProvider);
    final tasks = ref.watch(tasksProvider);
    final eventCount = events.maybeWhen(
      data: (list) =>
          list.where((e) => withinWeek(e['next_at'] as String?)).length,
      orElse: () => 0,
    );
    final taskCount = tasks.maybeWhen(
      data: (list) => list
          .where((t) => t['done'] != true && withinWeek(t['due_at'] as String?))
          .length,
      orElse: () => 0,
    );

    return _SectionCard(
      title: _title(context, 'calendar'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.homeCalendarSummary(eventCount, taskCount)),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: const Icon(Icons.calendar_month),
              label: Text(context.l10n.homeCalendarOpen),
              onPressed: () => context.push('/records/schedule/calendar'),
            ),
          ),
        ],
      ),
    );
  }
}

class _BirthdaysCard extends ConsumerWidget {
  const _BirthdaysCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = ref.watch(upcomingBirthdaysProvider);
    return _SectionCard(
      title: _title(context, 'birthdays'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: b.when(
        loading: () => Text(context.l10n.homeLoading),
        error: (e, _) => Text(context.l10n.homeBirthdaysError),
        data: (list) {
          if (list.isEmpty) return Text(context.l10n.homeBirthdaysEmpty);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final x in list.take(3))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '• ${x['name']} — ${x['next_date']}'
                    '${x['birth_calendar'] == 'lunar' ? context.l10n.familyBirthdayLunarSuffix : ''} · '
                    '${(x['days_until'] as int) == 0 ? context.l10n.familyBirthdayToday : context.l10n.familyBirthdayDday(x['days_until'] as int)}'
                    '${x['age'] != null ? context.l10n.familyBirthdayAge(x['age'] as int) : ''}',
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _MedicationsCard extends ConsumerWidget {
  const _MedicationsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = ref.watch(medicationsProvider);
    return _SectionCard(
      title: _title(context, 'medications'),
      child: meds.when(
        loading: () => Text(context.l10n.homeLoading),
        error: (e, _) => Text(context.l10n.homeMedsError),
        data: (list) {
          final withReminder = [
            for (final m in list)
              if ((m['remind_times'] as List?)?.isNotEmpty == true) m
          ];
          if (withReminder.isEmpty) {
            return Text(context.l10n.homeMedsEmpty);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final m in withReminder)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text('• ${m['name']} — ${(m['remind_times'] as List).join(', ')}'),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _MaintenanceCard extends ConsumerWidget {
  const _MaintenanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminders = ref.watch(remindersProvider);
    return reminders.maybeWhen(
      data: (list) {
        if (list.isEmpty) return const SizedBox.shrink();
        return _SectionCard(
          title: _title(context, 'maintenance'),
          color: Theme.of(context).colorScheme.errorContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final r in list)
                Text('• ${r['vehicle_name']} · ${r['item']}'
                    '${r['next_due_date'] != null ? context.l10n.homeMaintDueDate('${r['next_due_date']}') : ''}'
                    '${r['next_due_km'] != null ? context.l10n.homeMaintDueKm('${r['next_due_km']}') : ''}'),
            ],
          ),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class _QuickChatCard extends ConsumerStatefulWidget {
  const _QuickChatCard();

  @override
  ConsumerState<_QuickChatCard> createState() => _QuickChatCardState();
}

class _QuickChatCardState extends ConsumerState<_QuickChatCard> {
  bool _opening = false;

  /// 총괄비서(assistantKey=="main") 대화를 연다. 로컬 목록에 이미 있으면
  /// 즉시 이동, 없으면(아직 로딩 전이거나 한 번도 대화한 적 없음) get-or-create.
  Future<void> _openMainAssistant() async {
    if (_opening) return;
    final l10n = context.l10n;
    final convs = ref.read(conversationsProvider).asData?.value ?? const <Conversation>[];
    Conversation? bot;
    for (final c in convs) {
      if (c.isBotDm && c.assistantKey == 'main') {
        bot = c;
        break;
      }
    }
    if (bot != null) {
      _openConversation(context, bot);
      return;
    }
    setState(() => _opening = true);
    try {
      final res = await ref.read(apiClientProvider).post('/assistants/main/conversation', {});
      final convId = res['conversation_id'] as String?;
      if (convId == null) throw Exception(l10n.assistantDirCannotOpen);
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      context.push('/chat/$convId', extra: l10n.chatListBotNameAi);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.assistantDirOpenFailed('$e'))));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 대화 목록 변화(최초 로드·새로 생성됨)에 반응해 재빌드되도록 구독.
    ref.watch(conversationsProvider);
    return _SectionCard(
      title: _title(context, 'quick_chat'),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: _opening
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chat_bubble_outline),
              label: Text(context.l10n.homeQuickChatCta),
              onPressed: _opening ? null : _openMainAssistant,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.smart_toy_outlined, size: 18),
              label: Text(context.l10n.chatListBotDirectory),
              onPressed: () => context.push('/assistants'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 홈 최근 채팅 미리보기 텍스트. 삭제·카드·사진 우선 처리 후, 본문이 비고
/// 답장 미리보기가 있으면 "답장: …"로 폴백(IMP-58). chat_list_screen과 동일 규칙.
String _previewText(BuildContext context, Message last) {
  if (last.deleted) return context.l10n.chatListDeletedMessage;
  if (last.contentType == 'card') {
    return last.card?.fallbackText ?? context.l10n.chatListCard;
  }
  if (last.contentType == 'image') {
    return last.text.isNotEmpty ? last.text : context.l10n.chatListPhoto;
  }
  if (last.text.isNotEmpty) return last.text;
  final rp = last.replyPreview;
  if (rp != null && rp.text.isNotEmpty) {
    return context.l10n.chatListReplyPreview(rp.text);
  }
  return last.text;
}

class _RecentChatsCard extends ConsumerWidget {
  const _RecentChatsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final convs = ref.watch(conversationsProvider);
    return _SectionCard(
      title: _title(context, 'recent_chats'),
      child: convs.when(
        loading: () => Text(context.l10n.homeLoading),
        error: (e, _) => Text(context.l10n.homeChatsError),
        data: (list) {
          final visible = [for (final c in list) if (!c.archived) c]
            ..sort((a, b) {
              final am = a.lastMessage?.id ?? '';
              final bm = b.lastMessage?.id ?? '';
              return bm.compareTo(am);
            });
          if (visible.isEmpty) return Text(context.l10n.homeChatsEmpty);
          return Column(
            children: [
              for (final c in visible.take(4))
                Builder(builder: (context) {
                  final titleText = c.displayTitle ??
                      (c.isBotDm
                          ? context.l10n.chatListBotNameAi
                          : context.l10n.chatListConversation);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Avatar(
                        name: titleText,
                        isBot: c.isBotDm,
                        avatarUrl: c.avatarUrl,
                        emoji: c.isBotDm ? c.botEmoji : null,
                        radius: 16),
                    title: Text(titleText,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: c.lastMessage == null
                        ? null
                        : Text(_previewText(context, c.lastMessage!),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => _openConversation(context, c),
                  );
                }),
            ],
          );
        },
      ),
    );
  }
}
