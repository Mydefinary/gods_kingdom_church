import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';

/// 조 모임 탭(승인 교인 전용) — FR-GRP-01~04. 기수 단위 조 편성, 설교 나눔 질문과 조원 전용 댓글.
/// 지금은 골격(placeholder)만 둔다.
class CellGroupsScreen extends StatelessWidget {
  const CellGroupsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: '조 모임',
      description: '설교 나눔 · 나눔 질문 · 조원',
      icon: Icons.groups_outlined,
    );
  }
}
