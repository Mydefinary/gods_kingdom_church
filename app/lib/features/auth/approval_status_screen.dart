import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/roles.dart';
import '../../core/platform.dart';
import '../../core/widgets/church_logo.dart';
import '../assistant/ask_church_entry.dart';
import '../public/public_menu.dart';

/// 가입 승인 상태 안내(FR-AUTH-02, FR-APP-01) — 승인 대기·거절 사용자가 보는 유일한 화면(앱).
///
/// - pending: "가입이 접수되었습니다" + 승인 전에 쓸 수 있는 것(공개 메뉴·교회에 물어보기)
///   + 상태 새로고침. 회원가입 직후 라우터 가드가 이 화면으로 보낸다.
/// - rejected: 거절 안내 + 문의 방법(placeholder)
/// - approved: 정상 흐름에서는 라우터가 /home으로 보내므로 보이지 않는다(안전망으로 버튼만).
/// 웹은 방문자 권한으로 공개 메뉴를 계속 볼 수 있어 "공개 메뉴 보기"를 함께 둔다.
/// 이메일 인증 메일이 안 나가도(데모) 이 화면은 막히지 않는다(미인증 배너는 별도).
///
/// TODO(church): 14세 미만 보호자 동의 단계는 정책 확정 후 추가.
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
          '가입이 접수되었습니다.\n교회 관리자가 확인한 뒤 교인 공간이 열립니다.',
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
              if (status == ApprovalStatus.pending) ...[
                const SizedBox(height: 20),
                _MeanwhileCard(isWeb: isWeb),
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
              OutlinedButton.icon(
                onPressed: () => context.push(askChurchPath),
                icon: const Icon(Icons.chat_bubble_outline),
                label: const Text('교회에 물어보기'),
              ),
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

/// 승인 전에도 쓸 수 있는 것 안내(방문자 권한).
/// 웹은 공개 메뉴 5개를 계속 볼 수 있고, 앱·웹 모두 "교회에 물어보기"를 쓸 수 있다.
class _MeanwhileCard extends StatelessWidget {
  const _MeanwhileCard({required this.isWeb});
  final bool isWeb;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = <String>[
      if (isWeb) '공개 메뉴(교회 소개 · 10년의 기록 · 예배와 말씀 · 공동체 · 소식)',
      '교회에 물어보기(예배 시간 · 오시는 길 · 처음 오시는 분 안내)',
    ];
    return Card(
      key: const Key('approval-meanwhile'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('승인 전에도 이용할 수 있어요', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final t in items)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 4, right: 8),
                      child: Icon(Icons.check, size: 18, color: theme.colorScheme.primary),
                    ),
                    Expanded(child: Text(t, style: theme.textTheme.bodyLarge)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
