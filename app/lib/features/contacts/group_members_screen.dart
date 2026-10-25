import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import '../assistants/assistant_directory_screen.dart';
import '../billing/group_billing_screen.dart';

/// 그룹 멤버·비서 관리 — 멤버 보기 + 비서(봇) 초대/내보내기(Slack 봇형).
final groupMembersProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, conversationId) async {
  final res = await ref.read(apiClientProvider).get('/conversations/$conversationId/members');
  return [for (final m in res['members'] as List) (m as Map).cast<String, dynamic>()];
});

class GroupMembersScreen extends ConsumerWidget {
  const GroupMembersScreen({super.key, required this.conversationId, this.title});

  final String conversationId;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(groupMembersProvider(conversationId));
    return Scaffold(
      appBar: AppBar(title: Text(title == null ? context.l10n.groupMembersTitle : context.l10n.groupMembersTitleWith(title!))),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.smart_toy_outlined),
        label: Text(context.l10n.groupInviteBot),
        onPressed: () => _inviteAssistant(context, ref),
      ),
      body: members.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(context.l10n.groupMembersLoadFailed('$e'), textAlign: TextAlign.center)),
        data: (list) {
          final people = [for (final m in list) if (m['is_bot'] != true) m];
          final bots = [for (final m in list) if (m['is_bot'] == true) m];
          // 현재 사용자가 이 그룹의 방장(owner)인지 — 그룹 결제·할당 관리는 owner만.
          final myId = ref.watch(meProvider).asData?.value['id'] as String?;
          final isOwner = myId != null &&
              people.any((m) => m['user_id'] == myId && m['role'] == 'owner');
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              // 멤버용: 내 AI비서 할당량/사용량 (구독 활성 시에만 표시).
              GroupUsageCard(conversationId: conversationId),
              // 방장용: 그룹 결제 + 멤버별 할당 관리 진입.
              if (isOwner)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.workspace_premium_outlined),
                    title: Text(context.l10n.groupBillingTitle),
                    subtitle: Text(context.l10n.groupBillingSubtitle),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => GroupBillingScreen(
                          conversationId: conversationId,
                          title: title,
                        ),
                      ),
                    ),
                  ),
                ),
              if (bots.isNotEmpty) ...[
                Text(context.l10n.groupMembersBotsSection, style: Theme.of(context).textTheme.titleSmall),
                for (final b in bots)
                  ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.smart_toy)),
                    title: Text(b['nickname'] as String? ?? context.l10n.assistantFallbackName),
                    subtitle: Text(context.l10n.groupBotMentionHint),
                    trailing: IconButton(
                      icon: const Icon(Icons.exit_to_app),
                      tooltip: context.l10n.groupRemoveMember,
                      onPressed: () async {
                        await ref.read(apiClientProvider).delete(
                            '/conversations/$conversationId/assistants/${b['assistant_key']}');
                        ref.invalidate(groupMembersProvider(conversationId));
                      },
                    ),
                  ),
                const Divider(),
              ],
              Text(context.l10n.groupMembersPeopleCount(people.length), style: Theme.of(context).textTheme.titleSmall),
              for (final m in people)
                ListTile(
                  leading: Avatar(name: m['nickname'] as String? ?? '?'),
                  title: Text('${m['nickname'] ?? context.l10n.contactsUserFallback}'
                      '${m['role'] == 'owner' ? context.l10n.groupMembersOwnerSuffix : ''}'),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _inviteAssistant(BuildContext context, WidgetRef ref) async {
    final assistants = await ref.read(assistantsProvider.future);
    final modules = [for (final a in assistants) if (a['is_main'] != true) a];
    if (!context.mounted) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(context.l10n.groupSelectBotTitle)),
          for (final a in modules)
            ListTile(
              leading: Text(a['emoji'] as String? ?? '🤖', style: const TextStyle(fontSize: 22)),
              title: Text(a['name'] as String? ?? context.l10n.assistantFallbackName),
              subtitle: Text(a['description'] as String? ?? ''),
              onTap: () => Navigator.pop(context, a['key'] as String),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    try {
      await ref
          .read(apiClientProvider)
          .post('/conversations/$conversationId/assistants', {'assistant_key': picked});
      ref.invalidate(groupMembersProvider(conversationId));
    } on ApiException catch (e) {
      if (!context.mounted) return;
      if (e.status == 403) {
        await _showUpgradeDialog(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.groupInviteFailed('$e'))));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.groupInviteFailed('$e'))));
      }
    }
  }

  /// 무료 사용자가 비서 추가 시도 시 업그레이드 안내 (슬랙 봇 추가 게이팅과 동일 개념).
  Future<void> _showUpgradeDialog(BuildContext context) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.smart_toy_outlined),
        title: Text(context.l10n.groupBotPaidTitle),
        content: Text(context.l10n.groupBotPaidBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.l10n.groupPaidLater)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.l10n.chatAttachViewPlan)),
        ],
      ),
    );
    if (go == true && context.mounted) {
      context.push('/billing');
    }
  }
}
