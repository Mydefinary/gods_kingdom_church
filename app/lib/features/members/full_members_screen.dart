import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';

/// 정회원 모임(더보기) — FR-MBR-01·02. `is_full_member` 보유자만 진입(`canAccessFullMemberSpace`).
/// 지금은 골격(placeholder)만 둔다.
class FullMembersScreen extends StatelessWidget {
  const FullMembersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: '정회원 모임',
      description: '공지 · 자료실(정관·회의 자료)',
      icon: Icons.verified_user_outlined,
    );
  }
}
