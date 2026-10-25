import 'package:flutter/material.dart';

import 'public_page.dart';

/// 공개 메뉴 — 예배와 말씀. 설교 영상(유튜브 임베드)·주보(주차별 PDF)·찬양(FR-BUL).
/// 지금은 골격(placeholder)만 둔다.
class WorshipScreen extends StatelessWidget {
  const WorshipScreen({super.key});

  @override
  Widget build(BuildContext context) => PublicPage(menu: publicMenuOf('/worship'));
}
