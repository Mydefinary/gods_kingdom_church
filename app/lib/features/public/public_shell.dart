import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/widgets/church_logo.dart';
import 'public_menu.dart';

/// 공개 메뉴 셸(Flutter 웹 비로그인 첫 화면) — 상단: 로고·교회명·로그인 버튼,
/// 그 아래 공개 메뉴 5개 줄(benchmark 5.1). 하위 화면은 [child]로 그린다.
///
/// 오른쪽 버튼은 상태별로 바뀐다:
/// - 비로그인 → "로그인"(/login)
/// - 승인 대기·거절 → "가입 상태"(/approval)
/// - 승인 교인 → "교인 공간"(/home)
///
/// TODO(church): 퀵메뉴(PC 우측 고정·모바일 하단 바, FR-WEB-05)와 첫 화면 히어로
/// (FR-WEB-01)는 박정민 와이어프레임 확정 후 추가.
class PublicShell extends ConsumerWidget {
  const PublicShell({super.key, required this.location, required this.child});

  /// 현재 경로 — 선택된 메뉴 강조용.
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final scheme = Theme.of(context).colorScheme;

    final Widget action;
    if (!auth.loggedIn) {
      action = FilledButton(
        onPressed: () => context.go('/login'),
        child: const Text('로그인'),
      );
    } else if (auth.approvedMember) {
      action = FilledButton.tonal(
        onPressed: () => context.go('/home'),
        child: const Text('교인 공간'),
      );
    } else {
      action = OutlinedButton(
        onPressed: () => context.go('/approval'),
        child: const Text('가입 상태'),
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: InkWell(
          onTap: () => context.go(publicHomePath),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChurchLogo(size: 28),
              SizedBox(width: 8),
              Text('주의나라교회'),
            ],
          ),
        ),
        actions: [
          Padding(padding: const EdgeInsets.only(right: 12), child: action),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final m in publicMenus)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor:
                            location == m.path ? scheme.primary : scheme.onSurfaceVariant,
                        textStyle: TextStyle(
                          fontWeight:
                              location == m.path ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                      onPressed: () => context.go(m.path),
                      child: Text(m.title),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      body: child,
    );
  }
}
