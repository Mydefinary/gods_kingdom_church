// family_tree_lineage_layout_test.dart
// 족보형(lineage) 레이아웃 순수 계산 단위테스트.
//
// 검증 핵심:
//   * self는 중앙 세대(부모와 자식 사이): 부모는 위(작은 y), 자식은 아래(큰 y).
//   * 형제는 self와 같은 세대(같은 y).
//   * 부모 부부는 같은 세대 동일 행.
//   * 양가 부모 독립(이선경 부모가 김호아 부모와 안 섞임 — 노드/위치/링크).
//   * 고립 멤버·빈 입력 누락 없는 배치.
//   * 두 모드(couple/lineage)가 동일한 FamilyLayout 구조(노드·부부선·부모자식선) 반환.

import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/features/records/family_tree_layout.dart';

const self = 'self';
const spouse = 'spouse';
const p1 = 'p1', p2 = 'p2'; // 김호아 부모
const p3 = 'p3', p4 = 'p4'; // 이선경 부모
const s1 = 's1'; // 형제
const kid = 'kid'; // 자식

final _ids = [self, spouse, p1, p2, p3, p4, s1, kid];

final _parentRels = [
  {'parent_id': p1, 'child_id': self},
  {'parent_id': p2, 'child_id': self},
  {'parent_id': p1, 'child_id': s1},
  {'parent_id': p2, 'child_id': s1},
  {'parent_id': p3, 'child_id': spouse},
  {'parent_id': p4, 'child_id': spouse},
  {'parent_id': self, 'child_id': kid},
  {'parent_id': spouse, 'child_id': kid},
];

final _spouseRels = [
  {'a_id': self, 'b_id': spouse},
  {'a_id': p1, 'b_id': p2},
  {'a_id': p3, 'b_id': p4},
];

FamilyLayout _lineage() => computeLineageLayout(
      memberIds: _ids,
      parentRels: _parentRels,
      spouseRels: _spouseRels,
      selfId: self,
    );

void main() {
  group('누락 없는 배치', () {
    test('배우자 부모를 제외한 모든 멤버에 노드가 생성된다', () {
      // 족보형은 배우자 부모(p3·p4)를 제외하므로 그 둘만 빠진다.
      final l = _lineage();
      expect(l.nodes.keys.toSet(), equals(_ids.toSet().difference({p3, p4})));
    });

    test('고립 멤버도 누락 없이 배치된다', () {
      final l = computeLineageLayout(
        memberIds: const ['solo1', 'solo2'],
        parentRels: const [],
        spouseRels: const [],
      );
      expect(l.nodes.length, 2);
    });

    test('빈 입력 → 빈 노드', () {
      final l = computeLineageLayout(
        memberIds: const [],
        parentRels: const [],
        spouseRels: const [],
      );
      expect(l.nodes.isEmpty, isTrue);
    });
  });

  group('self 중앙 세대: 부모 위 / 자식 아래 / 형제 옆', () {
    test('부모는 self보다 위(작은 y)', () {
      final l = _lineage();
      expect(l.nodes[p1]!.y < l.nodes[self]!.y, isTrue);
      expect(l.nodes[p2]!.y < l.nodes[self]!.y, isTrue);
    });

    test('자식은 self보다 아래(큰 y)', () {
      final l = _lineage();
      expect(l.nodes[kid]!.y > l.nodes[self]!.y, isTrue);
    });

    test('형제는 self와 같은 세대(같은 y), 가로로 옆', () {
      final l = _lineage();
      expect(l.nodes[s1]!.y, l.nodes[self]!.y);
      expect((l.nodes[s1]!.x - l.nodes[self]!.x).abs() > 1.0, isTrue);
    });

    test('부모 부부(p1·p2)는 같은 세대 동일 행', () {
      final l = _lineage();
      expect(l.nodes[p1]!.y, l.nodes[p2]!.y);
    });

    test('배우자는 self와 같은 세대(같은 y)', () {
      final l = _lineage();
      expect(l.nodes[spouse]!.y, l.nodes[self]!.y);
    });
  });

  group('족보형: 내 부모만 (배우자 부모 제외)', () {
    test('배우자 부모(p3·p4)는 족보형 노드에 없다', () {
      final l = _lineage();
      expect(l.nodes.containsKey(p3), isFalse,
          reason: '족보형은 배우자(이선경) 부모를 트리에서 제외');
      expect(l.nodes.containsKey(p4), isFalse);
    });

    test('내 부모(p1·p2)는 족보형에 남고 self보다 위 세대', () {
      final l = _lineage();
      expect(l.nodes.containsKey(p1), isTrue);
      expect(l.nodes.containsKey(p2), isTrue);
      expect(l.nodes[p1]!.y < l.nodes[self]!.y, isTrue);
    });

    test('배우자 부모 연결선(p3→spouse, p4→spouse)도 족보형에서 제거', () {
      final l = _lineage();
      bool hasParent(String p, String c) =>
          l.parentLinks.any((e) => e.parentId == p && e.childId == c);
      expect(hasParent(p3, spouse), isFalse);
      expect(hasParent(p4, spouse), isFalse);
      // 배우자 부모 부부선도 사라진다.
      bool hasSpouse(String a, String b) => l.spouseLinks.any((e) =>
          (e.aId == a && e.bId == b) || (e.aId == b && e.bId == a));
      expect(hasSpouse(p3, p4), isFalse);
      // 내 라인은 유지.
      expect(hasParent(p1, self), isTrue);
      expect(hasParent(p1, spouse), isFalse);
    });

    test('부부형(couple)은 배우자 부모를 그대로 표시', () {
      final couple = computeCoupleLayout(
        memberIds: _ids,
        parentRels: _parentRels,
        spouseRels: _spouseRels,
        selfId: self,
      );
      expect(couple.nodes.containsKey(p3), isTrue,
          reason: '부부형은 양가 부모 모두 표시(변경 없음)');
      expect(couple.nodes.containsKey(p4), isTrue);
      expect(
          couple.parentLinks
              .any((e) => e.parentId == p3 && e.childId == spouse),
          isTrue);
    });
  });

  group('연결선 데이터', () {
    test('spouseLinks에 중심 부부·내 부모 부부 포함 (배우자 부모는 제외)', () {
      final l = _lineage();
      bool has(String a, String b) => l.spouseLinks.any((e) =>
          (e.aId == a && e.bId == b) || (e.aId == b && e.bId == a));
      expect(has(self, spouse), isTrue);
      expect(has(p1, p2), isTrue);
      // 배우자 부모(p3·p4) 부부선은 족보형에서 제외.
      expect(has(p3, p4), isFalse);
    });

    test('캔버스 크기가 양수', () {
      final l = _lineage();
      expect(l.width > 0, isTrue);
      expect(l.height > 0, isTrue);
    });
  });

  group('출생 순서 정렬 (같은 세대 형제 생년월일 오름차순)', () {
    test('형제는 생년월일 오름차순(연장자 왼쪽)으로 배치된다', () {
      // 호야(1990)가 김호수(1992)보다 형 → 더 왼쪽.
      final l = computeLineageLayout(
        memberIds: const [self, p1, p2, s1],
        parentRels: const [
          {'parent_id': p1, 'child_id': self},
          {'parent_id': p2, 'child_id': self},
          {'parent_id': p1, 'child_id': s1},
          {'parent_id': p2, 'child_id': s1},
        ],
        spouseRels: const [
          {'a_id': p1, 'b_id': p2},
        ],
        selfId: self,
        birthDates: const {self: '1990-12-03', s1: '1992-03-27'},
      );
      expect(l.nodes[self]!.y, l.nodes[s1]!.y, reason: '형제는 같은 세대 행');
      expect(l.nodes[self]!.x < l.nodes[s1]!.x, isTrue,
          reason: '연장자(호야 1990)가 더 왼쪽');
    });

    test('입력 순서와 무관하게 생년월일순으로 배치', () {
      const a = 'a', b = 'b', c = 'c';
      final l = computeLineageLayout(
        memberIds: const [self, p1, p2, b, c, a], // 뒤섞은 입력순
        parentRels: const [
          {'parent_id': p1, 'child_id': a},
          {'parent_id': p2, 'child_id': a},
          {'parent_id': p1, 'child_id': b},
          {'parent_id': p2, 'child_id': b},
          {'parent_id': p1, 'child_id': c},
          {'parent_id': p2, 'child_id': c},
        ],
        spouseRels: const [
          {'a_id': p1, 'b_id': p2},
        ],
        selfId: self,
        birthDates: const {
          a: '2001-01-01',
          b: '2003-01-01',
          c: '2005-01-01',
        },
      );
      expect(l.nodes[a]!.x < l.nodes[b]!.x, isTrue);
      expect(l.nodes[b]!.x < l.nodes[c]!.x, isTrue);
    });
  });

  group('두 모드는 동일한 출력 구조를 반환', () {
    test('lineage 노드/링크는 couple의 부분집합 (차이는 배우자 부모뿐)', () {
      final couple = computeCoupleLayout(
        memberIds: _ids,
        parentRels: _parentRels,
        spouseRels: _spouseRels,
        selfId: self,
      );
      final lineage = _lineage();

      // 부부형은 전체 멤버, 족보형은 배우자 부모(p3·p4)만 빠진 부분집합.
      expect(couple.nodes.keys.toSet(), _ids.toSet());
      expect(lineage.nodes.keys.toSet(), _ids.toSet().difference({p3, p4}));

      // 부모자식 링크: 족보형 ⊂ 부부형, 차이는 배우자 부모 링크뿐.
      Set<String> pl(FamilyLayout l) =>
          l.parentLinks.map((e) => '${e.parentId}>${e.childId}').toSet();
      expect(pl(lineage).difference(pl(couple)).isEmpty, isTrue,
          reason: '족보형 부모링크는 부부형의 부분집합');
      expect(pl(couple).difference(pl(lineage)),
          {'$p3>$spouse', '$p4>$spouse'});

      // 부부 링크: 족보형 ⊂ 부부형, 차이는 배우자 부모 부부선뿐.
      Set<String> sl(FamilyLayout l) => l.spouseLinks
          .map((e) => ([e.aId, e.bId]..sort()).join('+'))
          .toSet();
      expect(sl(lineage).difference(sl(couple)).isEmpty, isTrue);
      expect(sl(couple).difference(sl(lineage)), {([p3, p4]..sort()).join('+')});
    });
  });
}
