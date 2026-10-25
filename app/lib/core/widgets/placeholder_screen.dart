import 'package:flutter/material.dart';

/// 화면 골격용 공통 placeholder — 제목과 "준비 중" 안내만 표시한다.
///
/// 공개 메뉴·교인 탭 등 아직 콘텐츠가 없는 화면이 같은 모양을 쓰도록 한 곳에 둔다.
/// [showAppBar]가 false면 상위(공개 셸 등)가 앱바를 그리는 경우로, 본문만 그린다.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({
    super.key,
    required this.title,
    this.description,
    this.icon = Icons.construction_outlined,
    this.showAppBar = true,
    this.actions,
  });

  final String title;
  final String? description;
  final IconData icon;
  final bool showAppBar;
  final List<Widget>? actions;

  /// 모든 placeholder가 공유하는 안내 문구(테스트에서도 사용).
  static const comingSoon = '준비 중';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            if (description != null) ...[
              const SizedBox(height: 8),
              Text(description!,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  textAlign: TextAlign.center),
            ],
            const SizedBox(height: 16),
            Text(comingSoon, style: theme.textTheme.titleMedium),
          ],
        ),
      ),
    );
    if (!showAppBar) return body;
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: body,
    );
  }
}
