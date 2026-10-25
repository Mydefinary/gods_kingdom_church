import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 그룹 결제 + 멤버별 사용량 할당 관리 (BL-07).
///
/// owner: 그룹 결제 + 멤버별 할당량(AI비서 호출 횟수) 지정.
/// 멤버: 자기 할당량/사용량 조회 (GroupUsageCard).

/// owner용 — 멤버별 할당 목록(구독 현황 포함).
final groupAllocationsProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, conversationId) async {
  return ref
      .read(apiClientProvider)
      .get('/groups/$conversationId/allocations');
});

/// 멤버용 — 내 할당/사용량.
final myAllocationProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, conversationId) async {
  return ref
      .read(apiClientProvider)
      .get('/groups/$conversationId/my-allocation');
});

/// 그룹 구독 현황 (멤버 누구나).
final groupSubscriptionProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, conversationId) async {
  return ref
      .read(apiClientProvider)
      .get('/groups/$conversationId/subscription');
});

class GroupBillingScreen extends ConsumerWidget {
  const GroupBillingScreen({
    super.key,
    required this.conversationId,
    this.title,
  });

  final String conversationId;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allocs = ref.watch(groupAllocationsProvider(conversationId));

    Future<void> refresh() async {
      ref.invalidate(groupAllocationsProvider(conversationId));
      ref.invalidate(groupSubscriptionProvider(conversationId));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(title == null
            ? context.l10n.groupBillingTitle
            : context.l10n.groupBillingTitleWith(title!)),
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: allocs.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.l10n.groupBillingLoadFailed('$e'),
                    textAlign: TextAlign.center),
              ),
            ],
          ),
          data: (data) => _AllocationManager(
            conversationId: conversationId,
            data: data,
            onChanged: refresh,
          ),
        ),
      ),
    );
  }
}

class _AllocationManager extends ConsumerStatefulWidget {
  const _AllocationManager({
    required this.conversationId,
    required this.data,
    required this.onChanged,
  });

  final String conversationId;
  final Map<String, dynamic> data;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_AllocationManager> createState() => _AllocationManagerState();
}

class _AllocationManagerState extends ConsumerState<_AllocationManager> {
  late final Map<String, TextEditingController> _controllers;
  bool _saving = false;

  bool get _hasSubscription => widget.data['has_subscription'] == true;

  List<Map<String, dynamic>> get _members => [
        for (final m in (widget.data['members'] as List? ?? []))
          (m as Map).cast<String, dynamic>()
      ];

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final m in _members)
        m['user_id'] as String: TextEditingController(
          text: ((m['quota'] as num?)?.toInt() ?? 0).toString(),
        ),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _subscribe() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.groupBillingPayTitle),
        content: Text(context.l10n.groupBillingPayBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.l10n.commonCancel)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.l10n.groupBillingPay)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).post(
        '/groups/${widget.conversationId}/subscription',
        {'plan': 'family', 'total_quota': 1000},
      );
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.groupBillingPaid)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.groupBillingPayFailed('$e'))));
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final allocations = [
        for (final entry in _controllers.entries)
          {
            'user_id': entry.key,
            'quota': int.tryParse(entry.value.text.trim()) ?? 0,
          }
      ];
      await ref.read(apiClientProvider).put(
        '/groups/${widget.conversationId}/allocations',
        {'allocations': allocations},
      );
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.groupBillingAllocSaved)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.commonSaveFailed('$e'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final members = _members;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.l10n.groupBillingCardTitle,
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  _hasSubscription
                      ? context.l10n.groupBillingPoolCount(
                          (widget.data['total_quota'] as num?)?.toInt() ?? 0)
                      : context.l10n.groupBillingNotPaid,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (!_hasSubscription) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _subscribe,
                    icon: const Icon(Icons.payment),
                    label: Text(context.l10n.groupBillingPayCta),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(context.l10n.groupBillingAllocTitle,
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          context.l10n.groupBillingAllocDesc,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final m in members)
          _MemberRow(
            member: m,
            controller: _controllers[m['user_id'] as String]!,
            enabled: _hasSubscription && !_saving,
          ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: (_hasSubscription && !_saving) ? _save : null,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(context.l10n.groupBillingAllocSave),
        ),
      ],
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.member,
    required this.controller,
    required this.enabled,
  });

  final Map<String, dynamic> member;
  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final nickname =
        member['nickname'] as String? ?? context.l10n.groupBillingUserFallback;
    final isOwner = member['role'] == 'owner';
    final used = (member['used'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    isOwner
                        ? context.l10n.groupBillingOwnerName(nickname)
                        : nickname,
                    style: Theme.of(context).textTheme.titleSmall),
                Text(context.l10n.groupBillingUsedCount(used),
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          SizedBox(
            width: 96,
            child: TextField(
              controller: controller,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.end,
              decoration: InputDecoration(
                labelText: context.l10n.groupBillingQuotaLabel,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 멤버용 — 내 할당/사용량 카드. 그룹 멤버 화면 등에 임베드.
class GroupUsageCard extends ConsumerWidget {
  const GroupUsageCard({super.key, required this.conversationId});

  final String conversationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final my = ref.watch(myAllocationProvider(conversationId));
    return my.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (data) {
        if (data['active'] != true) return const SizedBox.shrink();
        final quota = (data['quota'] as num?)?.toInt() ?? 0;
        final used = (data['used'] as num?)?.toInt() ?? 0;
        final remaining = (data['remaining'] as num?)?.toInt() ?? 0;
        final ratio = quota > 0 ? (used / quota).clamp(0.0, 1.0) : 0.0;
        final exhausted = quota > 0 && used >= quota;
        final none = quota <= 0;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bolt_outlined, size: 18),
                    const SizedBox(width: 6),
                    Text(context.l10n.groupUsageTitle,
                        style: Theme.of(context).textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 8),
                if (none)
                  Text(context.l10n.groupUsageNone,
                      style: Theme.of(context).textTheme.bodySmall)
                else ...[
                  LinearProgressIndicator(value: ratio),
                  const SizedBox(height: 6),
                  Text(context.l10n.groupUsageStats(used, quota, remaining),
                      style: Theme.of(context).textTheme.bodySmall),
                  if (exhausted)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        context.l10n.groupUsageExhausted,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
