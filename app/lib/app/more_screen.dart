import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_controller.dart';
import '../core/auth/roles.dart';
import '../core/platform.dart';
import '../core/widgets/placeholder_screen.dart';
import '../features/assistant/ask_church_entry.dart';
import '../features/public/public_menu.dart';

/// 더보기 탭(benchmark 5.4) — 신청하기·공동의회·정회원·교적부·내 정보·설정 입구.
///
/// 역할별 항목 노출은 UI 편의일 뿐이고, 각 경로는 라우터 가드가 다시 검사한다.
class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(authProvider).access;
    final isWeb = ref.watch(isWebProvider);

    Widget tile(IconData icon, String title, String? subtitle, VoidCallback onTap) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );

    return Scaffold(
      appBar: AppBar(title: const Text('더보기')),
      body: ListView(
        children: [
          tile(Icons.assignment_outlined, '신청하기', '심방 · 행사 참여 · 장소 사용 · 기도 요청 (후속)', () {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('신청하기: ${PlaceholderScreen.comingSoon}')));
          }),
          tile(Icons.how_to_vote_outlined, '공동의회', null, () => context.push('/assembly')),
          if (canAccessFullMemberSpace(access))
            tile(Icons.verified_user_outlined, '정회원 모임', null, () => context.push('/full-members')),
          if (canManageDirectory(access))
            tile(Icons.contacts_outlined, '교인 명부', '후속 선택 모듈', () => context.push('/members')),
          tile(Icons.chat_bubble_outline, '교회에 물어보기', '예배 시간 · 오시는 길 등 AI 안내',
              () => context.push(askChurchPath)),
          const Divider(),
          tile(Icons.account_circle_outlined, '내 정보', null, () => context.push('/profile')),
          tile(Icons.settings_outlined, '설정', null, () => context.push('/settings')),
          if (canAccessAdminConsole(access))
            tile(Icons.admin_panel_settings_outlined, '관리자', '가입 승인 · 역할 · 감사 로그',
                () => context.push('/admin')),
          if (isWeb) ...[
            const Divider(),
            tile(Icons.public, '공개 메뉴 보기', '교회 소개 · 10년의 기록 · 예배와 말씀 · 공동체 · 소식',
                () => context.go(publicHomePath)),
          ],
        ],
      ),
    );
  }
}
