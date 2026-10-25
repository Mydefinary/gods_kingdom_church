import 'package:flutter/material.dart';

import 'public_page.dart';

/// 공개 메뉴 — 소식. 공지·행사 일정·최근 갤러리(FR-WEB-06).
/// 지금은 골격(placeholder)만 둔다.
class NewsScreen extends StatelessWidget {
  const NewsScreen({super.key});

  @override
  Widget build(BuildContext context) => PublicPage(menu: publicMenuOf('/news'));
}
