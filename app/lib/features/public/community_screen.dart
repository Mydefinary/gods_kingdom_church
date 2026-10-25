import 'package:flutter/material.dart';

import 'public_page.dart';

/// 공개 메뉴 — 공동체. 조 모임 소개·학생부·나눔(FR-WEB-06). 기도 제목은 로그인 교인만.
/// 지금은 골격(placeholder)만 둔다.
class CommunityScreen extends StatelessWidget {
  const CommunityScreen({super.key});

  @override
  Widget build(BuildContext context) => PublicPage(menu: publicMenuOf('/community'));
}
