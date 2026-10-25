import 'dart:math' show min;

import 'package:flutter/material.dart';

/// 모바일 폭 프레임의 최대 가로폭(px).
const double _kMobileFrameMaxWidth = 460.0;

/// 좁은 뷰포트(모바일) 판정 임계값(px). 이하이면 풀폭 유지.
const double _kNarrowBreakpoint = 600.0;

/// 웹/넓은 뷰포트(데스크톱 브라우저 등)에서 콘텐츠를 모바일 폭 프레임으로
/// 중앙 정렬하고, 양옆에 중립 거터를 둔다. 좁은 화면(실기기 모바일)은
/// 콘텐츠를 변경 없이 풀폭으로 통과시킨다.
class ResponsiveFrame extends StatelessWidget {
  const ResponsiveFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final screenWidth = mq.size.width;

    // 좁은 화면(모바일): 그대로 풀폭 통과 — 모바일 회귀 없음.
    if (screenWidth <= _kNarrowBreakpoint) {
      return child;
    }

    final theme = Theme.of(context);
    // 프레임 내부가 보게 될 가로폭 — 화면폭과 최대폭 중 작은 값.
    final frameWidth = min(screenWidth, _kMobileFrameMaxWidth);

    return ColoredBox(
      // 양옆 거터 배경색은 테마에서 파생(중립). krds_theme 직접 참조 금지.
      color: theme.colorScheme.surfaceContainerHighest,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _kMobileFrameMaxWidth),
          // Material로 감싸 스낵바/잉크웰/배경 페인트가 프레임 내부에서
          // 올바르게 동작하도록 함(프레임 컬럼이 투명/회색으로 보이지 않게).
          child: Material(
            type: MaterialType.canvas,
            color: theme.scaffoldBackgroundColor,
            // 자식이 읽는 MediaQuery.size.width가 프레임 폭이 되도록 재주입.
            // padding/viewInsets/viewPadding은 원본 유지(키보드 하단 인셋 통과).
            child: MediaQuery(
              data: mq.copyWith(
                size: Size(frameWidth, mq.size.height),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
