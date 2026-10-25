import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';

/// 기도 탭(승인 교인 전용) — FR-PRY-01~04. 공개 범위(나만/조/전체)·요일·시각 푸시·중보 응답.
/// 기도 원문은 AI 색인 제외 대상(NFR-07).
/// 지금은 골격(placeholder)만 둔다.
class PrayerScreen extends StatelessWidget {
  const PrayerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderScreen(
      title: '기도',
      description: '기도 제목 · 중보 \'기도했어요\' · 응답된 기도',
      icon: Icons.volunteer_activism_outlined,
    );
  }
}
