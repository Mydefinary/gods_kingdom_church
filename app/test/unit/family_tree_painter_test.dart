// ──────────────────────────────────────────────
// family_tree_painter_test.dart
//
// 부모→자식 연결선 라우팅 검증 (회귀: 외동/중심부부 멤버 분기 끊김).
//
// 핵심 케이스:
//   이남승·박정미 → 이선경(외동). 이선경은 중심 부부 멤버라 부모보다
//   여러 티어 아래 + 가로로 멀리 떨어져 배치된다. 이때 부모 분기선이
//   이선경 도형 "상단 중앙"(top-center)에 정확히 닿아야 한다(허공 끊김 X).
//
// _TreePainter 가 그리는 모든 drawLine 세그먼트를 가짜 Canvas로 수집한 뒤,
// 어떤 세그먼트의 끝점이 자식 도형 상단 중앙과 (부동소수 오차 내) 일치하는지
// 확인한다.
// ──────────────────────────────────────────────
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/features/records/family_tree_layout.dart';
import 'package:church_app/features/records/family_tree_screen.dart';

/// drawLine 호출만 기록하는 가짜 Canvas.
class _RecordingCanvas implements Canvas {
  final List<(Offset, Offset)> lines = [];

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => lines.add((p1, p2));

  // 나머지 Canvas API는 페인터가 호출하지 않으므로 무시.
  @override
  void noSuchMethod(Invocation invocation) {}
}

/// 어떤 점(target)이 수집된 세그먼트의 끝점 중 하나와 거의 일치하는지.
bool _hasEndpointNear(List<(Offset, Offset)> lines, Offset target, double eps) {
  for (final (a, b) in lines) {
    if ((a - target).distance <= eps) return true;
    if ((b - target).distance <= eps) return true;
  }
  return false;
}

/// 세 점이 직각(orthogonal) 경로로 끊김 없이 이어지는지: target 으로 내려오는
/// 수직 세그먼트가 존재하는지 확인 (x 동일, target.y 에서 끝남).
bool _hasVerticalIntoTarget(
    List<(Offset, Offset)> lines, Offset target, double eps) {
  for (final (a, b) in lines) {
    final isVertical = (a.dx - b.dx).abs() <= eps;
    if (!isVertical) continue;
    final sameX = (a.dx - target.dx).abs() <= eps;
    if (!sameX) continue;
    final endsAtTarget =
        (a.dy - target.dy).abs() <= eps || (b.dy - target.dy).abs() <= eps;
    if (endsAtTarget) return true;
  }
  return false;
}

void main() {
  // 외동(중심 부부 멤버)이 부모보다 여러 티어 아래인 케이스.
  final members = ['p1', 'p2', 'p3', 'p4', 'b1', 'b2', 's1', 's2'];
  final parentRels = [
    // 김홍재·강정화 → 김호수, 호야
    {'parent_id': 'p1', 'child_id': 'b1'},
    {'parent_id': 'p2', 'child_id': 'b1'},
    {'parent_id': 'p1', 'child_id': 's1'},
    {'parent_id': 'p2', 'child_id': 's1'},
    // 이남승·박정미 → 이선경(외동)
    {'parent_id': 'p3', 'child_id': 's2'},
    {'parent_id': 'p4', 'child_id': 's2'},
  ];
  final spouseRels = [
    {'a_id': 'p1', 'b_id': 'p2'},
    {'a_id': 'p3', 'b_id': 'p4'},
    {'a_id': 'b1', 'b_id': 'b2'},
    {'a_id': 's1', 'b_id': 's2'}, // 호야·이선경 (중심)
  ];

  /// 자식 도형 상단 중앙 좌표. (도형은 셀 정중앙에 그려짐.)
  Offset childTopCenter(FamilyLayout layout, String childId) {
    final n = layout.nodes[childId]!;
    final cx = n.x + layout.cardW / 2;
    final shapeCenterY = n.y + debugBoxH / 2;
    final topEdgeY = shapeCenterY - debugShapeDiameter / 2;
    return Offset(cx, topEdgeY);
  }

  List<(Offset, Offset)> paintAndRecord(FamilyLayout layout) {
    final painter = debugTreePainter(layout);
    final rec = _RecordingCanvas();
    painter.paint(rec, ui.Size(layout.width, layout.height));
    return rec.lines;
  }

  test('외동(중심 부부 멤버)이 여러 티어 아래일 때 분기선이 자식 도형 상단 중앙에 닿는다',
      () {
    final layout = computeCoupleLayout(
      memberIds: members,
      parentRels: parentRels,
      spouseRels: spouseRels,
      selfId: 's1',
    );

    // 이선경(s2)은 부모(p3·p4)보다 여러 티어 아래여야 의미 있는 케이스.
    expect(layout.nodes['s2']!.y, greaterThan(layout.nodes['p3']!.y + 200),
        reason: '이선경이 부모와 여러 티어 떨어져 있어야 회귀 케이스가 성립');

    final lines = paintAndRecord(layout);
    final target = childTopCenter(layout, 's2');

    expect(_hasEndpointNear(lines, target, 0.5), isTrue,
        reason: '연결선 끝점이 이선경 도형 상단 중앙에 닿아야 함(허공 끊김 금지)');
    expect(_hasVerticalIntoTarget(lines, target, 0.5), isTrue,
        reason: '자식 상단 중앙으로 수직 직각 분기가 내려와 도형 가장자리에 접해야 함');
  });

  test('부부 부모의 자녀 트렁크는 부부선 높이(도형 중심 y)에서 시작한다', () {
    final layout = computeCoupleLayout(
      memberIds: members,
      parentRels: parentRels,
      spouseRels: spouseRels,
      selfId: 's1',
    );
    final lines = paintAndRecord(layout);

    // 김홍재(p1)·강정화(p2) 부부선 높이 = 도형 중심 y, 중점 x.
    final pa = layout.nodes['p1']!;
    final pb = layout.nodes['p2']!;
    final spouseLineY = pa.y + debugBoxH / 2; // 부부 가로선 = 도형 중심 y
    final midX = ((pa.x + layout.cardW / 2) + (pb.x + layout.cardW / 2)) / 2;

    // 부부선 중점(midX, spouseLineY)에서 아래로 내려가는 수직 트렁크 세그먼트가 있어야 한다.
    bool hasTrunkFromMidpoint = false;
    for (final (a, b) in lines) {
      final isVertical = (a.dx - b.dx).abs() <= 0.5;
      if (!isVertical) continue;
      if ((a.dx - midX).abs() > 0.5) continue;
      // 한 끝점이 부부선 높이에서 시작하고 다른 끝점은 그 아래(자식 쪽)여야 한다.
      final startsAtLine = (a.dy - spouseLineY).abs() <= 0.5 ||
          (b.dy - spouseLineY).abs() <= 0.5;
      final goesDown = a.dy > spouseLineY + 0.5 || b.dy > spouseLineY + 0.5;
      if (startsAtLine && goesDown) hasTrunkFromMidpoint = true;
    }
    expect(hasTrunkFromMidpoint, isTrue,
        reason: '트렁크가 부부 가로선의 중점(높이=도형 중심)에서 아래로 내려가야 함');
  });

  test('형제가 있는 자식들도 각자 도형 상단 중앙에 닿는다', () {
    final layout = computeCoupleLayout(
      memberIds: members,
      parentRels: parentRels,
      spouseRels: spouseRels,
      selfId: 's1',
    );
    final lines = paintAndRecord(layout);

    // 김홍재·강정화 → 김호수(b1), 호야(s1): 둘 다 접점에 닿아야 함.
    for (final c in ['b1', 's1']) {
      final target = childTopCenter(layout, c);
      expect(_hasVerticalIntoTarget(lines, target, 0.5), isTrue,
          reason: '$c 도형 상단 중앙에 수직 분기가 닿아야 함');
    }
  });
}
