import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';
import 'public_menu.dart';

/// 공개 메뉴 화면 공통 골격 — 제목·하위 항목·"준비 중"만 표시한다.
/// 앱바·메뉴 줄은 [PublicShell]이 그리므로 여기서는 본문만 그린다.
class PublicPage extends StatelessWidget {
  const PublicPage({super.key, required this.menu});

  final PublicMenu menu;

  @override
  Widget build(BuildContext context) {
    return PlaceholderScreen(
      title: menu.title,
      description: menu.subItems.join(' · '),
      icon: menu.icon,
      showAppBar: false,
    );
  }
}

PublicMenu publicMenuOf(String path) => publicMenus.firstWhere((m) => m.path == path);
