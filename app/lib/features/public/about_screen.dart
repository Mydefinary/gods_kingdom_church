import 'package:flutter/material.dart';

import 'public_page.dart';

/// 공개 메뉴 — 교회 소개. 인사말·비전·섬기는 사람들·예배 시간·오시는 길·새가족 안내(FR-WEB-03).
/// 지금은 골격(placeholder)만 둔다.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) => PublicPage(menu: publicMenuOf('/about'));
}
