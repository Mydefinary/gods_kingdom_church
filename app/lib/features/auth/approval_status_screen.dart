import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/roles.dart';
import '../../core/platform.dart';
import '../../core/widgets/church_logo.dart';
import '../public/public_menu.dart';

/// 가입 승인 상태 안내(FR-AUTH-02, FR-APP-01) — 승인 대기·거절 사용자가 보는 유일한 화면(앱).
///
/// - pending: "관리자 승인을 기다리고 있어요" + 상태 새로고침
/// - rejected: 거절 안내 + 문의 방법(placeholder)
/// - approved: 정상 흐름에서는 라우터가 /home으로 보내므로 보이지 않는다(안전망으로 버튼만).
/// 웹은 방문자 권한으로 공개 메뉴를 계속 볼 수 있어 "공개 메뉴 보기"를 함께 둔다.
///
/// TODO(church): 이름·동의(14세 미만 보호자 동의) 입력 단계는 서버 가입 API 확정 후 추가.
class ApprovalStatusScreen extends ConsumerStatefulWidget {
  const ApprovalStatusScreen({super.key});

  @override
  ConsumerState<ApprovalStatusScreen> createState() => _ApprovalStatusScreenState();
}

class _ApprovalStatusScreenState extends ConsumerState<ApprovalStatusScreen> {
  bool _refreshing = false;

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await ref.read(authProvider.notifier).refreshAccess();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('상태를 불러오지 못했어요: $e')));
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final isWeb = ref.watch(isWebProvider);
    final status = auth.access.status;
    final theme = Theme.of(context);

    final (IconData icon, String title, String body) = switch (status) {
      ApprovalStatus.pending => (
          Icons.hourglass_top_outlined,
          '승인 대기 중',
          '가입 신청이 접수되었어요.\n관리자(담임목사·시스템 관리자)가 확인한 뒤 승인하면 교인 기능을 쓸 수 있어요.',
        ),
      ApprovalStatus.rejected => (
          Icons.block_outlined,
          '가입이 승인되지 않았어요',
          '교인 확인이 되지 않아 승인되지 않았어요.\n교회에 직접 문의해 주세요. (문의 방법 준비 중)',
        ),
      ApprovalStatus.approved => (
          Icons.check_circle_outline,
          '승인되었어요',
          '교인 공간으로 이동할 수 있어요.',
        ),
    };

    return Scaffold(
      appBar: AppBar(title: const Text('가입 상태')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ChurchLogo(size: 56),
              const SizedBox(height: 16),
              Icon(icon, size: 40, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              Text(body, style: theme.textTheme.bodyLarge, textAlign: TextAlign.center),
              if (auth.nickname != null) ...[
                const SizedBox(height: 12),
                Text('계정: ${auth.nickname}', style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 24),
              if (status == ApprovalStatus.pending)
                FilledButton.icon(
                  onPressed: _refreshing ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('상태 새로고침'),
                ),
              if (status == ApprovalStatus.approved)
                FilledButton(
                  onPressed: () => context.go('/home'),
                  child: const Text('교인 공간으로'),
                ),
              if (isWeb) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => context.go(publicHomePath),
                  child: const Text('공개 메뉴 보기'),
                ),
              ],
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => ref.read(authProvider.notifier).logout(),
                child: const Text('로그아웃'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
