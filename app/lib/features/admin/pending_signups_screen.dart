import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/widgets/error_retry.dart';
import 'pending_signups.dart';

/// 관리자 콘솔 › 가입 승인 대기 목록(FR-ADM-02) — 담임목사·시스템 관리자.
///
/// 진입은 라우터 가드(`/admin/*` → `canAccessAdminConsole`)가, 데이터·처리 권한은
/// 서버(`/members/pending`·`/members/{id}/approve|reject`)가 최종 판단한다.
class PendingSignupsScreen extends ConsumerStatefulWidget {
  const PendingSignupsScreen({super.key});

  static const title = '가입 승인 대기';
  static const emptyText = '승인을 기다리는 가입 신청이 없어요.';
  static const loadErrorText = '가입 대기 목록을 불러오지 못했어요.';
  static const forbiddenText = '담임목사·시스템 관리자만 볼 수 있어요.';

  @override
  ConsumerState<PendingSignupsScreen> createState() => _PendingSignupsScreenState();
}

class _PendingSignupsScreenState extends ConsumerState<PendingSignupsScreen> {
  /// 처리 중인 계정 id — 같은 항목의 버튼을 잠근다(중복 요청 방지).
  final _busy = <String>{};

  Future<void> _refresh() async {
    ref.invalidate(pendingSignupsProvider);
    try {
      await ref.read(pendingSignupsProvider.future);
    } catch (_) {
      // 오류는 화면의 error 상태가 보여 준다.
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  String _failText(Object e, String action) {
    if (e is ApiException) {
      if (e.status == 403) return '$action 권한이 없어요.';
      if (e.status == 404) return '이미 처리됐거나 없는 계정이에요. 목록을 새로고침할게요.';
    }
    return '$action하지 못했어요. 잠시 후 다시 시도해 주세요.';
  }

  Future<void> _run(PendingSignup p, String action, Future<void> Function() call,
      String doneText) async {
    setState(() => _busy.add(p.id));
    try {
      await call();
      _toast(doneText);
      ref.invalidate(pendingSignupsProvider);
    } catch (e) {
      _toast(_failText(e, action));
      if (e is ApiException && e.status == 404) ref.invalidate(pendingSignupsProvider);
    } finally {
      if (mounted) setState(() => _busy.remove(p.id));
    }
  }

  Future<void> _approve(PendingSignup p) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _ApproveDialog(signup: p),
    );
    if (name == null) return;
    await _run(
      p,
      '승인',
      () => ref.read(pendingSignupActionsProvider).approve(p.id, name: name),
      '${name.trim().isEmpty ? p.nickname : name.trim()}님을 승인했어요.',
    );
  }

  Future<void> _reject(PendingSignup p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('가입을 거절할까요?'),
        content: Text('${p.nickname}님의 가입 신청을 거절합니다. '
            '거절된 계정은 방문자 권한으로만 쓸 수 있어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('거절'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(
      p,
      '거절',
      () => ref.read(pendingSignupActionsProvider).reject(p.id),
      '${p.nickname}님의 가입을 거절했어요.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(pendingSignupsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text(PendingSignupsScreen.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '새로고침',
            onPressed: async.isLoading ? null : _refresh,
          ),
        ],
      ),
      body: async.when(
        skipLoadingOnRefresh: false,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorRetry(
          message: e is ApiException && e.status == 403
              ? PendingSignupsScreen.forbiddenText
              : PendingSignupsScreen.loadErrorText,
          onRetry: () => ref.invalidate(pendingSignupsProvider),
        ),
        data: (items) => RefreshIndicator(
          onRefresh: _refresh,
          child: items.isEmpty
              ? ListView(
                  // 빈 상태에서도 당겨서 새로고침이 되도록 스크롤 가능하게 둔다.
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 120),
                    Icon(Icons.how_to_reg_outlined, size: 48),
                    SizedBox(height: 12),
                    Center(child: Text(PendingSignupsScreen.emptyText)),
                  ],
                )
              : ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: items.length + 1,
                  separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text('대기 ${items.length}건 · 이름과 계정을 확인한 뒤 승인해 주세요.',
                            style: Theme.of(context).textTheme.bodySmall),
                      );
                    }
                    final p = items[i - 1];
                    return _PendingTile(
                      signup: p,
                      busy: _busy.contains(p.id),
                      onApprove: () => _approve(p),
                      onReject: () => _reject(p),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _PendingTile extends StatelessWidget {
  const _PendingTile({
    required this.signup,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final PendingSignup signup;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sub = [
      if (signup.email != null) signup.email!,
      if (signup.createdAt != null) '신청 ${_date(signup.createdAt!)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(signup.nickname, style: theme.textTheme.titleMedium),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(sub, style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(right: 12),
                  child: SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              OutlinedButton(
                key: ValueKey('reject-${signup.id}'),
                onPressed: busy ? null : onReject,
                child: const Text('거절'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: ValueKey('approve-${signup.id}'),
                onPressed: busy ? null : onApprove,
                child: const Text('승인'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 승인 확인 — 교인 이름(교적용)을 확인·수정한다. 확인 시 이름(빈 문자열 가능), 취소 시 null.
class _ApproveDialog extends StatefulWidget {
  const _ApproveDialog({required this.signup});
  final PendingSignup signup;

  @override
  State<_ApproveDialog> createState() => _ApproveDialogState();
}

class _ApproveDialogState extends State<_ApproveDialog> {
  late final _name = TextEditingController(text: widget.signup.nickname);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('가입을 승인할까요?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('승인하면 성도 권한으로 교인 공간을 쓸 수 있어요.'),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            maxLength: 50,
            decoration: const InputDecoration(
              labelText: '교인 이름',
              helperText: '교회에서 부르는 이름. 비우면 가입 이름을 씁니다.',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _name.text),
          child: const Text('승인'),
        ),
      ],
    );
  }
}
