import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';

/// 교인 명부(후속 선택 모듈, P2) — FR-CHR-02·04. 담임목사·시스템 관리자 전체 CRUD(`canManageDirectory`).
/// 전화번호·주소·생년월일 전체·세례 기록은 저장하지 않는다(PRD 5.14). 접근은 전건 감사 로그.
/// 지금은 골격(placeholder)만 둔다.
class MemberDirectoryScreen extends StatelessWidget {
  const MemberDirectoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: '교인 명부',
      description: '이름 · 역할 · 소속 조 · 정회원 여부(최소 필드)',
      icon: Icons.contacts_outlined,
    );
  }
}
