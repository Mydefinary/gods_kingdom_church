import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';

/// 공동의회(더보기) — FR-ASM-01~04. 안건 자료는 정회원만 열람, 회의록은 서기 작성·담임목사 확정
/// (`canWriteAssemblyMinutes`). 앱 전자투표는 정관 확인 후(Q9).
/// 지금은 골격(placeholder)만 둔다.
class AssemblyScreen extends StatelessWidget {
  const AssemblyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: '공동의회',
      description: '소집 공고 · 안건과 자료 · 출석 · 의결 결과 · 회의록',
      icon: Icons.how_to_vote_outlined,
    );
  }
}
