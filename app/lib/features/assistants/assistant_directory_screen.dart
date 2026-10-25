import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../chat/chat_providers.dart';

/// 비서 디렉터리 — 모든 비서를 보여주고(미개설 포함), 선택하면 개인 대화를 열어준다.
/// (향후 비서별 구독/과금 진입점)
final assistantsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/assistants');
  return [for (final a in res['assistants'] as List) (a as Map).cast<String, dynamic>()];
});

class AssistantDirectoryScreen extends ConsumerWidget {
  const AssistantDirectoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assistants = ref.watch(assistantsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.chatListBotDirectory)),
      body: assistants.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(context.l10n.assistantDirLoadFailed('$e'), textAlign: TextAlign.center)),
        data: (list) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
              child: Text(
                context.l10n.assistantDirIntro,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            for (final a in list) _AssistantTile(assistant: a),
            const SizedBox(height: 8),
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text(context.l10n.assistantDirMarketTile),
                subtitle: Text(context.l10n.assistantDirMarketSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/assistants/market'),
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.add_link),
                title: Text(context.l10n.assistantDirConnectTile),
                subtitle: Text(context.l10n.assistantDirConnectSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/assistants/connections'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AssistantTile extends ConsumerStatefulWidget {
  const _AssistantTile({required this.assistant});
  final Map<String, dynamic> assistant;

  @override
  ConsumerState<_AssistantTile> createState() => _AssistantTileState();
}

class _AssistantTileState extends ConsumerState<_AssistantTile> {
  bool _opening = false;

  Future<void> _open() async {
    setState(() => _opening = true);
    final l10n = context.l10n;
    final a = widget.assistant;
    try {
      String? convId = a['conversation_id'] as String?;
      convId ??= (await ref
              .read(apiClientProvider)
              .post('/assistants/${a['key']}/conversation', {}))['conversation_id']
          as String?;
      if (convId == null) throw Exception(l10n.assistantDirCannotOpen);
      // 새로 생겼을 수 있으니 대화 목록 새로고침
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      context.push('/chat/$convId', extra: a['name'] as String?);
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
    final a = widget.assistant;
    final isMain = a['is_main'] == true;
    final hasChat = a['conversation_id'] != null;
    final avatarUrl = a['avatar_url'] as String?;
    return Card(
      child: ListTile(
        leading: _AssistantAvatar(
          avatarUrl: avatarUrl,
          emoji: a['emoji'] as String? ?? '🤖',
          isMain: isMain,
        ),
        title: Row(children: [
          Flexible(child: Text(a['name'] as String? ?? context.l10n.assistantFallbackName, overflow: TextOverflow.ellipsis)),
          if (isMain)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(context.l10n.assistantMainBadge, style: Theme.of(context).textTheme.labelSmall),
            ),
        ]),
        subtitle: Text(a['description'] as String? ?? ''),
        trailing: _opening
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: context.l10n.assistantDirSettingsTooltip,
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () =>
                      context.push('/assistants/${a['key']}/settings', extra: a),
                ),
                TextButton(onPressed: _open, child: Text(hasChat ? context.l10n.assistantDirOpen : context.l10n.assistantDirStartChat)),
              ]),
        onTap: _opening ? null : _open,
      ),
    );
  }
}

/// 비서 디렉터리 리스트의 원형 아바타.
/// owner가 지정한 사진(avatar_url)이 있으면 헤더 인증 바이트로 원형 표시,
/// 없으면 이모지(메인은 강조 배경).
class _AssistantAvatar extends ConsumerWidget {
  const _AssistantAvatar({
    required this.avatarUrl,
    required this.emoji,
    required this.isMain,
  });

  final String? avatarUrl;
  final String emoji;
  final bool isMain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    Widget emojiAvatar() => CircleAvatar(
          backgroundColor:
              isMain ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          child: Text(emoji, style: const TextStyle(fontSize: 20)),
        );

    if (avatarUrl == null) return emojiAvatar();

    final photo = ref.watch(userPhotoProvider(avatarUrl!));
    final Uint8List? bytes = photo.maybeWhen(
      data: (b) => (b != null && b.isNotEmpty) ? b : null,
      orElse: () => null,
    );
    if (bytes != null) {
      return ClipOval(
        child: Image.memory(
          bytes,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }
    return emojiAvatar();
  }
}
