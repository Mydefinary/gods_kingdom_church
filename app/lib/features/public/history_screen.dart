import 'package:flutter/material.dart';

import 'public_page.dart';

/// 공개 메뉴 — 10년의 기록. 연도별 타임라인·행사 앨범·주요 순간·감사 인사(FR-HIS·FR-EVT).
/// 지금은 골격(placeholder)만 둔다.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) => PublicPage(menu: publicMenuOf('/history'));
}
