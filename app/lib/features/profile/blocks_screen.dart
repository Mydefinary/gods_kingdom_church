import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import 'block_providers.dart';

/// 차단 목록 화면 (BL-26) — 내가 차단한 사용자 표시 + 차단 해제.
class BlocksScreen extends ConsumerWidget {
  const BlocksScreen({super.key});

  Future<void> _unblock(
    BuildContext context,
    WidgetRef ref,
    String userId,
    String name,
  ) async {
    try {
      await unblockUser(ref, userId);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.blocksUnblocked(name))));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.blocksUnblockFailed('$e'))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocks = ref.watch(blocksProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.profileBlocksTitle)),
      body: blocks.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(context.l10n.blocksLoadFailed('$e'), textAlign: TextAlign.center)),
        data: (list) {
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  context.l10n.blocksEmpty,
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(blocksProvider),
            child: ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final b = list[i];
                final name = b['nickname'] as String? ?? context.l10n.contactsUserFallback;
                final userId = b['user_id'] as String;
                return ListTile(
                  leading: Avatar(name: name, avatarUrl: b['avatar_url'] as String?),
                  title: Text(name),
                  trailing: OutlinedButton(
                    onPressed: () => _unblock(context, ref, userId, name),
                    child: Text(context.l10n.blocksUnblock),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
