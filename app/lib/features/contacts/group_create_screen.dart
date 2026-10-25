import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import '../chat/chat_providers.dart';
import 'new_chat_screen.dart';

/// 새 그룹 만들기 — 연락처에서 멤버 선택 + 제목. 생성 후 방으로 이동(비서는 방에서 초대).
class GroupCreateScreen extends ConsumerStatefulWidget {
  const GroupCreateScreen({super.key});

  @override
  ConsumerState<GroupCreateScreen> createState() => _GroupCreateScreenState();
}

class _GroupCreateScreenState extends ConsumerState<GroupCreateScreen> {
  final _title = TextEditingController();
  final Set<String> _selected = {};
  bool _creating = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_selected.isEmpty) return;
    setState(() => _creating = true);
    try {
      final res = await ref.read(apiClientProvider).post('/conversations', {
        'type': 'group',
        'member_ids': _selected.toList(),
        'title': _title.text.trim().isEmpty ? null : _title.text.trim(),
      });
      final convId = res['id'] as String;
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      context.pushReplacement(
        '/chat/$convId',
        extra: _title.text.trim().isEmpty ? context.l10n.groupFallbackName : _title.text.trim(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.groupCreateFailed('$e'))));
        setState(() => _creating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(contactsProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.groupNew),
        actions: [
          TextButton(
            onPressed: (_selected.isEmpty || _creating) ? null : _create,
            child: _creating
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(context.l10n.groupCreateButton(_selected.length)),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _title,
              decoration: InputDecoration(
                labelText: context.l10n.groupNameLabel,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text(context.l10n.groupSelectMembers)),
          ),
          Expanded(
            child: contacts.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text(context.l10n.contactsLoadFailed('$e'))),
              data: (list) => list.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(context.l10n.groupNoContacts,
                            textAlign: TextAlign.center),
                      ),
                    )
                  : ListView(children: [
                      for (final c in list)
                        CheckboxListTile(
                          secondary: Avatar(name: (c['alias'] ?? c['nickname']) as String? ?? '?'),
                          title: Text((c['alias'] ?? c['nickname']) as String? ?? context.l10n.contactsUserFallback),
                          subtitle: Text(c['email'] as String? ?? ''),
                          value: _selected.contains(c['user_id']),
                          onChanged: (v) => setState(() {
                            final id = c['user_id'] as String;
                            if (v == true) {
                              _selected.add(id);
                            } else {
                              _selected.remove(id);
                            }
                          }),
                        ),
                    ]),
            ),
          ),
        ],
      ),
    );
  }
}
