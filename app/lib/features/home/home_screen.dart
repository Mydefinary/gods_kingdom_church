import 'package:flutter/material.dart';

import '../../core/widgets/placeholder_screen.dart';
import '../assistant/ask_church_entry.dart';

/// 교인 홈 탭 — 소식·주보·설교(benchmark 5.4). 지금은 골격과 "궁금한 점 물어보기" 입구만 둔다.
///
/// 세바스찬의 가족 대시보드(일정·생일·복약·정비 위젯)는 교회 앱 범위가 아니라
/// 제거했다. 실제 콘텐츠는 서버 bulletin·event 모듈이 생기면 연결한다.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('홈')),
      body: ListView(
        children: const [
          AskChurchEntryCard(),
          PlaceholderScreen(
            title: '홈',
            description: '소식 · 이번 주 주보 · 최근 설교',
            icon: Icons.home_outlined,
            showAppBar: false,
          ),
        ],
      ),
    );
  }
}
