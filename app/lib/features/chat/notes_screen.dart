import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 비서 노트 뷰어 — 비서가 save_note로 기록한 대화별 노트(.md형). 읽기 전용.
final conversationNotesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, conversationId) async {
  final res = await ref.read(apiClientProvider).get('/conversations/$conversationId/notes');
  return [for (final n in res['notes'] as List) (n as Map).cast<String, dynamic>()];
});

class NotesScreen extends ConsumerWidget {
  const NotesScreen({super.key, required this.conversationId, this.title});

  final String conversationId;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(conversationNotesProvider(conversationId));
    return Scaffold(
      appBar: AppBar(title: Text(title == null ? context.l10n.notesTitle : context.l10n.notesTitleWith(title!))),
      body: notes.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(context.l10n.notesLoadFailed(e.toString()), textAlign: TextAlign.center)),
        data: (list) {
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  context.l10n.notesEmpty,
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              for (final n in list)
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.sticky_note_2_outlined),
                    title: Text(n['title'] as String? ?? context.l10n.notesDefaultTitle),
                    subtitle: n['updated_at'] != null
                        ? Text(_date(n['updated_at'] as String),
                            style: Theme.of(context).textTheme.bodySmall)
                        : null,
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [SelectableText(n['content'] as String? ?? '')],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  String _date(String iso) {
    final d = DateTime.parse(iso).toLocal();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
}
