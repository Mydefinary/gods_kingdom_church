import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import '../chat/chat_providers.dart';
import '../profile/block_providers.dart';
import 'dm_request_providers.dart';

/// 받은/보낸 대화 요청 관리 화면(승인·거절·철회).
class DmRequestsScreen extends ConsumerWidget {
  const DmRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.profileDmRequestTitle),
          bottom: TabBar(tabs: [
            Tab(text: context.l10n.dmRequestsTabIncoming),
            Tab(text: context.l10n.dmRequestsTabOutgoing),
          ]),
        ),
        body: const TabBarView(children: [
          _IncomingTab(),
          _OutgoingTab(),
        ]),
      ),
    );
  }
}

class _IncomingTab extends ConsumerWidget {
  const _IncomingTab();

  Future<void> _accept(BuildContext context, WidgetRef ref, String reqId,
      String name) async {
    try {
      final res =
          await ref.read(apiClientProvider).post('/dm-requests/$reqId/accept', {});
      ref.invalidate(incomingRequestsProvider);
      ref.invalidate(incomingRequestCountProvider);
      ref.read(conversationsProvider.notifier).refresh();
      final convId = res['conversation_id'] as String?;
      if (context.mounted && convId != null) {
        context.push('/chat/$convId', extra: name);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.dmRequestsApproveFailed('$e'))));
      }
    }
  }

  Future<void> _reject(BuildContext context, WidgetRef ref, String reqId) async {
    try {
      await ref.read(apiClientProvider).post('/dm-requests/$reqId/reject', {});
      ref.invalidate(incomingRequestsProvider);
      ref.invalidate(incomingRequestCountProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.dmRequestsRejectFailed('$e'))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reqs = ref.watch(incomingRequestsProvider);
    return reqs.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(context.l10n.dmRequestsLoadFailed('$e'))),
      data: (list) {
        if (list.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(context.l10n.dmRequestsIncomingEmpty, textAlign: TextAlign.center),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(incomingRequestsProvider),
          child: ListView.separated(
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final r = list[i];
              final other = (r['other'] as Map?)?.cast<String, dynamic>();
              final name = other?['nickname'] as String? ?? context.l10n.contactsUserFallback;
              final requesterId = other?['id'] as String?;
              final msg = r['message'] as String?;
              // IMP-32: 요청자의 짧은 자기소개(≤20자)를 있으면 함께 표시.
              final intro = (r['intro'] as String?)?.trim();
              final hasIntro = intro != null && intro.isNotEmpty;
              final hasMsg = msg != null && msg.isNotEmpty;
              return ListTile(
                leading: Avatar(name: name, avatarUrl: other?['avatar_url'] as String?),
                title: Text(name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hasIntro)
                      Text('"$intro"',
                          style: const TextStyle(fontStyle: FontStyle.italic)),
                    Text(
                      hasMsg
                          ? msg
                          : (hasIntro
                              ? (other?['email'] as String? ?? '')
                              : (other?['email'] as String? ?? context.l10n.dmRequestsDefaultIntro)),
                    ),
                  ],
                ),
                isThreeLine: hasIntro && (hasMsg || (other?['email'] != null)),
                trailing: Wrap(spacing: 4, children: [
                  if (requesterId != null)
                    PopupMenuButton<String>(
                      tooltip: context.l10n.contactsMore,
                      icon: const Icon(Icons.more_vert),
                      onSelected: (v) {
                        if (v == 'block') {
                          confirmAndBlock(context, ref,
                              userId: requesterId, name: name);
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'block', child: Text(context.l10n.commonBlock)),
                      ],
                    ),
                  IconButton(
                    tooltip: context.l10n.dmRequestsReject,
                    icon: const Icon(Icons.close),
                    onPressed: () => _reject(context, ref, r['id'] as String),
                  ),
                  FilledButton(
                    onPressed: () =>
                        _accept(context, ref, r['id'] as String, name),
                    child: Text(context.l10n.dmRequestsApprove),
                  ),
                ]),
              );
            },
          ),
        );
      },
    );
  }
}

class _OutgoingTab extends ConsumerWidget {
  const _OutgoingTab();

  Future<void> _withdraw(BuildContext context, WidgetRef ref, String reqId) async {
    try {
      await ref.read(apiClientProvider).delete('/dm-requests/$reqId');
      ref.invalidate(outgoingRequestsProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.dmRequestsWithdrawFailed('$e'))));
      }
    }
  }

  String _statusLabel(BuildContext context, String s) => switch (s) {
        'pending' => context.l10n.dmRequestsStatusPending,
        'accepted' => context.l10n.dmRequestsStatusApproved,
        'rejected' => context.l10n.dmRequestsStatusRejected,
        _ => s,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reqs = ref.watch(outgoingRequestsProvider);
    return reqs.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(context.l10n.dmRequestsLoadFailed('$e'))),
      data: (list) {
        if (list.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(context.l10n.dmRequestsOutgoingEmpty, textAlign: TextAlign.center),
            ),
          );
        }
        return ListView.separated(
          itemCount: list.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final r = list[i];
            final other = (r['other'] as Map?)?.cast<String, dynamic>();
            final name = other?['nickname'] as String? ?? context.l10n.contactsUserFallback;
            final status = r['status'] as String? ?? 'pending';
            return ListTile(
              leading: Avatar(name: name),
              title: Text(name),
              subtitle: Text(_statusLabel(context, status)),
              trailing: status == 'pending'
                  ? TextButton(
                      onPressed: () => _withdraw(context, ref, r['id'] as String),
                      child: Text(context.l10n.dmRequestsWithdraw),
                    )
                  : null,
            );
          },
        );
      },
    );
  }
}
