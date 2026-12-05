import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/roles.dart';
import '../../core/widgets/placeholder_screen.dart';

/// 관리자 콘솔 첫 화면(PRD 5.13) — 담임목사·시스템 관리자 전용(라우터 가드 `canAccessAdminConsole`).
///
/// 항목은 골격만 둔다. 실제 처리·권한 판단은 서버 API가 최종으로 한다.
/// TODO(church): Cloudflare Access·관리자 TOTP 2FA 연동(NFR-03·14), PC 화면용 레이아웃(ADR 0002).
class AdminHomeScreen extends ConsumerWidget {
  const AdminHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(authProvider).access;
    void soon(String name) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$name: ${PlaceholderScreen.comingSoon}')));

    Widget item(IconData icon, String title, String subtitle, {VoidCallback? onTap}) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap ?? () => soon(title),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('관리자')),
      body: ListView(
        children: [
          item(Icons.how_to_reg_outlined, '가입 승인 대기', '이름·계정 확인 → 승인/거절 (FR-ADM-02)',
              onTap: () => context.push('/admin/pending')),
          if (access.has(Role.sysadmin))
            item(Icons.admin_panel_settings_outlined, '역할 부여·회수', '시스템 관리자 (FR-ADM-03)'),
          if (access.has(Role.pastor))
            item(Icons.verified_outlined, '정회원 지정', '담임목사 (FR-ADM-03)'),
          if (canManageContent(access))
            item(Icons.edit_note_outlined, '콘텐츠 관리', '공지·주보·행사·타임라인·설교 (FR-ADM-01)'),
          item(Icons.mark_email_unread_outlined, '새가족 문의 접수함', 'FR-ADM-05'),
          item(Icons.history_outlined, '감사 로그', '누가 언제 무엇을 바꾸거나 열람했는지 (FR-ADM-04)'),
          item(Icons.monitor_heart_outlined, '상태', '/health · 미러링 대기 건수 (FR-ADM-07)'),
          const Divider(),
          // 세바스찬에서 가져온 AI 도우미 템플릿 관리(Phase 3 AI 행정 도우미 때 재검토).
          if (access.has(Role.sysadmin))
            item(Icons.smart_toy_outlined, 'AI 도우미 템플릿', 'AI 행정 도우미 템플릿(Phase 3 재검토)',
                onTap: () => context.push('/admin/templates')),
        ],
      ),
    );
  }
}
