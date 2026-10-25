import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_controller.dart';
import '../core/i18n/locale_controller.dart';
import '../core/platform.dart';
import '../core/sync/account_sync.dart';
import '../features/chat/chat_providers.dart';
import '../features/onboarding/onboarding.dart';
import 'router.dart' show memberTabMessengerIndex;

/// 승인 교인 전용 하단 탭 5개(홈/메신저/기도/조 모임/더보기, benchmark 5.4).
/// 웹에서는 메신저 탭을 숨긴다(앱 전용, PRD Q18) — 보이는 탭 인덱스를 브랜치 인덱스로 매핑.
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

  /// 화면에 보이는 탭 → 셸 브랜치 인덱스. 웹은 메신저 브랜치를 건너뛴다.
  List<int> _visibleBranches(bool isWeb) => [
        for (var i = 0; i < 5; i++)
          if (!(isWeb && i == memberTabMessengerIndex)) i,
      ];

  void _onTap(List<int> branches, int visibleIndex) {
    final index = branches[visibleIndex];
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
    final branches = _visibleBranches(ref.watch(isWebProvider));
    final current = branches.indexOf(widget.navigationShell.currentIndex);
    final all = [
      NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home), label: l10n.navHome),
      NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: l10n.navMessenger),
      NavigationDestination(icon: const Icon(Icons.volunteer_activism_outlined), selectedIcon: const Icon(Icons.volunteer_activism), label: l10n.navPrayer),
      NavigationDestination(icon: const Icon(Icons.groups_outlined), selectedIcon: const Icon(Icons.groups), label: l10n.navCellGroups),
      NavigationDestination(icon: const Icon(Icons.more_horiz), selectedIcon: const Icon(Icons.more_horiz), label: l10n.navMore),
    ];
    return Scaffold(
      body: Column(
        children: [
          if (showReconnecting) const _ConnectionBanner(),
          Expanded(child: widget.navigationShell),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: current < 0 ? 0 : current,
        onDestinationSelected: (i) => _onTap(branches, i),
        // 첫 사용자 인지를 위해 아이콘과 글자 라벨을 항상 병행 표기(IMP-24).
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [for (final b in branches) all[b]],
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
