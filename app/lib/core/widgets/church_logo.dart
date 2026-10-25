import 'package:flutter/material.dart';

/// 교회 로고(placeholder) — `assets/images/logo_placeholder.png`.
/// 정식 로고는 박혜빈(design/) 시안 확정 후 같은 경로의 파일만 교체한다.
class ChurchLogo extends StatelessWidget {
  const ChurchLogo({super.key, this.size = 32});

  final double size;

  static const assetPath = 'assets/images/logo_placeholder.png';

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      assetPath,
      width: size,
      height: size,
      semanticLabel: '주의나라교회 로고',
      // 테스트 환경 등에서 에셋 로딩 실패 시 아이콘으로 대체(레이아웃 유지).
      errorBuilder: (_, _, _) => Icon(Icons.church, size: size),
    );
  }
}
