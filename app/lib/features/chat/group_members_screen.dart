import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';

/// 그룹 대화 멤버 보기(조별 대화·전체 공지 채널 등).
///
/// 세바스찬 `contacts/group_members_screen.dart`에서 가져오되, 비서(봇) 초대·
/// 그룹 결제 진입은 교회 앱 범위가 아니라 제거했다. 조 편성과 멤버 자동 동기화
/// (FR-MSG-02)는 서버가 담당하므로 앱은 조회만 한다.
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
      appBar: AppBar(
          title: Text(title == null
              ? context.l10n.groupMembersTitle
              : context.l10n.groupMembersTitleWith(title!))),
      body: members.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(context.l10n.groupMembersLoadFailed('$e'), textAlign: TextAlign.center)),
        data: (list) {
          final people = [for (final m in list) if (m['is_bot'] != true) m];
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text(context.l10n.groupMembersPeopleCount(people.length),
                  style: Theme.of(context).textTheme.titleSmall),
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
}
