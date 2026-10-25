import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_controller.dart';
import '../core/i18n/locale_controller.dart';
import '../core/sync/account_sync.dart';
import '../features/chat/chat_providers.dart';
import '../features/onboarding/onboarding.dart';

/// 앱 루트 네비게이션 — 첫 화면은 홈 대시보드(커스터마이즈 가능). 채팅/기록/프로필 탭 병행.
/// StatefulShellRoute.indexedStack의 셸 — 각 탭의 state를 IndexedStack처럼 보존한다.
class RootNav extends ConsumerStatefulWidget {
  const RootNav({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<RootNav> createState() => _RootNavState();
}

class _RootNavState extends ConsumerState<RootNav> {
  @override
  void initState() {
    super.initState();
    // 첫 진입 온보딩(IMP-01) — 최초 1회만. 셸이 첫 프레임을 그린 뒤 노출한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeShowOnboarding(context);
    });
  }

  void _onTap(int index) {
    // 같은 탭 재선택 시 해당 탭의 루트로 복귀(GoRouter 권장 패턴).
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    // 로그인 동안 계정 변경(WS user.updated) 실시간 동기화 리스너 유지.
    ref.watch(accountSyncProvider);
    final l10n = context.l10n;
    // WS 연결 상태 — 로그인 상태에서 끊겼을 때만 상단 재연결 배너를 노출.
    // 스트림 무발신(연결 시도 전)은 true로 간주해 오탐 배너를 막는다.
    final loggedIn = ref.watch(authProvider).loggedIn;
    final wsConnected = ref.watch(wsConnectedProvider).value ?? true;
    final showReconnecting = loggedIn && !wsConnected;
    return Scaffold(
      body: Column(
        children: [
          if (showReconnecting) const _ConnectionBanner(),
          Expanded(child: widget.navigationShell),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: widget.navigationShell.currentIndex,
        onDestinationSelected: _onTap,
        // 첫 사용자 인지를 위해 아이콘과 글자 라벨을 항상 병행 표기(IMP-24).
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home), label: l10n.navHome),
          NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: l10n.navPeopleChat),
          NavigationDestination(icon: const Icon(Icons.smart_toy_outlined), selectedIcon: const Icon(Icons.smart_toy), label: l10n.navAssistantChat),
          NavigationDestination(icon: const Icon(Icons.folder_shared_outlined), selectedIcon: const Icon(Icons.folder_shared), label: l10n.navRecords),
          NavigationDestination(icon: const Icon(Icons.account_circle_outlined), selectedIcon: const Icon(Icons.account_circle), label: l10n.navProfile),
        ],
      ),
    );
  }
}

/// WS 연결이 끊겨 재연결을 시도하는 동안 앱 셸 상단에 표시하는 얇은 배너.
/// KRDS 톤(surfaceContainerHighest)으로 은은하게, 복구되면 부모가 자동으로 숨긴다.
class _ConnectionBanner extends StatelessWidget {
  const _ConnectionBanner();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 30,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 8),
              Text(
                context.l10n.connectionReconnecting,
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
