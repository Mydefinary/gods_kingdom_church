// family_tree_layout_test.dart
// 부부 중심(couple-centered) 레이아웃 순수 계산 단위테스트.
//
// 검증 핵심 (참조: docs/가계도.drawio):
//   * 중심 부부(본인+배우자)는 최하단 동일 행, 본인 좌/배우자 우.
//   * 형제는 중심 부부보다 1티어 위, 부모는 2티어 위.
//   * 본인 가족(왼쪽)과 배우자 가족(오른쪽) 좌우 분리.
//   * 양가 부모 독립(이선경 부모가 김호아 부모와 안 섞임).
//   * 중심 부부의 자식은 아래.
//   * 누락 없는 배치.

import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/features/records/family_tree_layout.dart';

// ── 참조 그림 기반 데이터 ─────────────────────────────
//  본인측: 부모 김홍재(p1)·강정화(p2) / 형제 김호수(s1)·그 배우자 최예진(s2)
//  배우자측: 부모 이남승(p3)·박정미(p4) / 형제 이선우(s3)·이도영(s4)
//  중심부부: 김호아(self) ↔ 이선경(spouse)
const self = 'self'; // 김호아
const spouse = 'spouse'; // 이선경
const p1 = 'p1', p2 = 'p2'; // 김호아 부모
const p3 = 'p3', p4 = 'p4'; // 이선경 부모
const s1 = 's1', s2 = 's2'; // 김호수, 최예진(김호수 배우자)
const s3 = 's3', s4 = 's4'; // 이선우, 이도영

final _ids = [self, spouse, p1, p2, p3, p4, s1, s2, s3, s4];

final _parentRels = [
  // 김호아 부모
  {'parent_id': p1, 'child_id': self},
  {'parent_id': p2, 'child_id': self},
  // 김호수(형제)도 같은 부모
  {'parent_id': p1, 'child_id': s1},
  {'parent_id': p2, 'child_id': s1},
  // 이선경 부모
  {'parent_id': p3, 'child_id': spouse},
  {'parent_id': p4, 'child_id': spouse},
  // 이선우·이도영(배우자 형제)도 같은 부모
  {'parent_id': p3, 'child_id': s3},
  {'parent_id': p4, 'child_id': s3},
  {'parent_id': p3, 'child_id': s4},
  {'parent_id': p4, 'child_id': s4},
];

final _spouseRels = [
  {'a_id': self, 'b_id': spouse},
  {'a_id': p1, 'b_id': p2},
  {'a_id': p3, 'b_id': p4},
  {'a_id': s1, 'b_id': s2}, // 김호수 ↔ 최예진
];

FamilyLayout _layout() => FamilyTreeLayout(
      memberIds: _ids,
      parentRels: _parentRels,
      spouseRels: _spouseRels,
      selfId: self,
    ).layout();

void main() {
  group('누락 없는 배치', () {
    test('모든 멤버에 노드가 생성된다', () {
      final l = _layout();
      expect(l.nodes.keys.toSet(), equals(_ids.toSet()));
    });

    test('고립 멤버도 누락 없이 배치된다', () {
      final l = FamilyTreeLayout(
        memberIds: const ['solo1', 'solo2'],
        parentRels: const [],
        spouseRels: const [],
      ).layout();
      expect(l.nodes.length, 2);
    });

    test('빈 입력 → 빈 노드', () {
      final l = FamilyTreeLayout(
        memberIds: const [],
        parentRels: const [],
        spouseRels: const [],
      ).layout();
      expect(l.nodes.isEmpty, isTrue);
    });
  });

  group('중심 부부 최하단 동일 행', () {
    test('본인과 배우자는 같은 y(최하단 행)에 있다', () {
      final l = _layout();
      expect(l.nodes[self]!.y, l.nodes[spouse]!.y,
          reason: '중심 부부는 동일 행');
    });

    test('중심 부부 행이 부모/형제보다 아래(더 큰 y)에 있다', () {
      final l = _layout();
      final coupleY = l.nodes[self]!.y;
      expect(coupleY > l.nodes[s1]!.y, isTrue, reason: '형제보다 아래');
      expect(coupleY > l.nodes[p1]!.y, isTrue, reason: '부모보다 아래');
    });

    test('본인은 좌측, 배우자는 우측 (충분히 띄움)', () {
      final l = _layout();
      expect(l.nodes[self]!.x < l.nodes[spouse]!.x, isTrue);
      final gap = l.nodes[spouse]!.x - l.nodes[self]!.x;
      expect(gap > l.cardW, isTrue, reason: '본인-배우자 사이가 카드폭 이상 벌어짐');
    });

    test('배우자 없으면 본인 단독 fallback (배치됨)', () {
      final l = FamilyTreeLayout(
        memberIds: const [self, p1, p2],
        parentRels: const [
          {'parent_id': p1, 'child_id': self},
          {'parent_id': p2, 'child_id': self},
        ],
        spouseRels: const [
          {'a_id': p1, 'b_id': p2},
        ],
        selfId: self,
      ).layout();
      expect(l.nodes.containsKey(self), isTrue);
      // 부모는 본인보다 위.
      expect(l.nodes[p1]!.y < l.nodes[self]!.y, isTrue);
    });
  });

  group('티어 규칙 (형제 1티어 위, 부모 2티어 위)', () {
    test('형제는 중심 부부와 부모 사이(중간 행)에 있다', () {
      final l = _layout();
      final coupleY = l.nodes[self]!.y;
      final sibY = l.nodes[s1]!.y;
      final parentY = l.nodes[p1]!.y;
      expect(sibY < coupleY, isTrue, reason: '형제는 중심보다 위');
      expect(sibY > parentY, isTrue, reason: '형제는 부모보다 아래');
    });

    test('부모 부부(김홍재·강정화)는 같은 y(동일 행)', () {
      final l = _layout();
      expect(l.nodes[p1]!.y, l.nodes[p2]!.y);
    });

    test('형제(김호수)와 그 배우자(최예진)는 같은 행, 인접', () {
      final l = _layout();
      expect(l.nodes[s1]!.y, l.nodes[s2]!.y);
      final dx = (l.nodes[s1]!.x - l.nodes[s2]!.x).abs();
      expect(dx > 0 && dx < l.cardW * 2, isTrue);
    });
  });

  group('형제 좌우 배치 (나의 형제 ← 나 — 배우자 → 배우자 형제)', () {
    // 요구 좌우 순서: [나의 형제들 … 나(self) — 배우자 … 배우자의 형제들]
    //  * 나의 형제(김호수 s1)는 나(self)보다 왼쪽 바깥.
    //  * 배우자 형제(이선우 s3·이도영 s4)는 배우자(spouse)보다 오른쪽 바깥.
    test('나의 형제 x < 나 x < 배우자 x < 배우자 형제 x', () {
      final l = _layout();
      final myselfX = l.nodes[self]!.x;
      final spouseX = l.nodes[spouse]!.x;
      // 나의 형제는 나보다 왼쪽.
      expect(l.nodes[s1]!.x < myselfX, isTrue,
          reason: '나의 형제(김호수)는 나보다 왼쪽 바깥');
      // 나 < 배우자.
      expect(myselfX < spouseX, isTrue, reason: '나는 배우자보다 왼쪽');
      // 배우자 형제는 배우자보다 오른쪽.
      expect(l.nodes[s3]!.x > spouseX, isTrue,
          reason: '배우자 형제(이선우)는 배우자보다 오른쪽 바깥');
      expect(l.nodes[s4]!.x > spouseX, isTrue,
          reason: '배우자 형제(이도영)는 배우자보다 오른쪽 바깥');
    });

    test('배우자 형제들끼리 생년월일 오름차순(연장자 왼쪽) 유지', () {
      final l = FamilyTreeLayout(
        memberIds: const [self, spouse, p3, p4, s3, s4],
        parentRels: const [
          {'parent_id': p3, 'child_id': spouse},
          {'parent_id': p4, 'child_id': spouse},
          {'parent_id': p3, 'child_id': s3},
          {'parent_id': p4, 'child_id': s3},
          {'parent_id': p3, 'child_id': s4},
          {'parent_id': p4, 'child_id': s4},
        ],
        spouseRels: const [
          {'a_id': self, 'b_id': spouse},
          {'a_id': p3, 'b_id': p4},
        ],
        selfId: self,
        birthDates: const {s3: '1991-01-01', s4: '1996-01-01'},
      ).layout();
      // 연장 형제(s3 1991)가 막내(s4 1996)보다 왼쪽.
      expect(l.nodes[s3]!.x < l.nodes[s4]!.x, isTrue,
          reason: '배우자 형제 그룹 내부도 연장자 왼쪽');
      // 둘 다 배우자보다 오른쪽.
      expect(l.nodes[s3]!.x > l.nodes[spouse]!.x, isTrue);
      expect(l.nodes[s4]!.x > l.nodes[spouse]!.x, isTrue);
    });
  });

  group('본인/배우자 좌우 분리 + 양가 부모 독립', () {
    test('배우자 가족(부모/형제)은 본인 가족보다 오른쪽 영역', () {
      final l = _layout();
      // 본인측 최대 x < 배우자측 최소 x 가 되어야 영역 분리.
      final selfSide = [self, p1, p2, s1, s2];
      final spouseSide = [spouse, p3, p4, s3, s4];
      double selfMaxRight = selfSide
          .map((id) => l.nodes[id]!.x + l.cardW)
          .reduce((a, b) => a > b ? a : b);
      double spouseMinLeft =
          spouseSide.map((id) => l.nodes[id]!.x).reduce((a, b) => a < b ? a : b);
      expect(spouseMinLeft >= selfMaxRight - l.cardW, isTrue,
          reason: '본인 영역과 배우자 영역이 좌우로 분리되어야 함 '
              '(selfMaxRight=$selfMaxRight, spouseMinLeft=$spouseMinLeft)');
    });

    test('이선경 부모(이남승·박정미)는 김호아 부모(김홍재·강정화)와 다른 노드·위치', () {
      final l = _layout();
      expect(l.nodes.containsKey(p1), isTrue);
      expect(l.nodes.containsKey(p3), isTrue);
      expect((l.nodes[p1]!.x - l.nodes[p3]!.x).abs() > 1.0, isTrue,
          reason: '양가 부모가 같은 자리에 겹치면 안 됨');
    });

    test('parentLinks: 이남승→이선경 있고, 이남승→김호아 없다', () {
      final l = _layout();
      bool has(String p, String c) =>
          l.parentLinks.any((e) => e.parentId == p && e.childId == c);
      expect(has(p3, spouse), isTrue);
      expect(has(p3, self), isFalse, reason: '양가 부모가 섞이면 안 됨');
      expect(has(p1, self), isTrue);
      expect(has(p1, spouse), isFalse);
    });
  });

  group('중심 부부의 자식은 아래', () {
    test('자식은 중심 부부보다 아래(더 큰 y)에 배치', () {
      final l = FamilyTreeLayout(
        memberIds: const [self, spouse, 'kid'],
        parentRels: const [
          {'parent_id': self, 'child_id': 'kid'},
          {'parent_id': spouse, 'child_id': 'kid'},
        ],
        spouseRels: const [
          {'a_id': self, 'b_id': spouse},
        ],
        selfId: self,
      ).layout();
      final coupleY = l.nodes[self]!.y;
      expect(l.nodes['kid']!.y > coupleY, isTrue, reason: '자식은 아래');
      // 자식은 중심 부부 중앙 부근.
      final mid = (l.nodes[self]!.x + l.nodes[spouse]!.x + l.cardW) / 2;
      final kidCenter = l.nodes['kid']!.x + l.cardW / 2;
      expect((kidCenter - mid).abs() < l.cardW * 2, isTrue,
          reason: '자식은 중심 부부 중앙 밑 부근');
    });
  });

  group('출생 순서 정렬 (형제/자식 생년월일 오름차순, 연장자=왼쪽)', () {
    // 부부형: 중심 본인(self)은 형제 줄 우측(중심 하단)에 두는 규칙 유지하되,
    // 형제들끼리는 생년월일 오름차순(연장자=왼쪽)으로 정렬한다.
    // 형 김호수(1992-03-27) < 막내 김호강(1995-...) → 김호수가 더 왼쪽.
    test('형제들끼리 생년월일 오름차순(연장자 왼쪽)으로 배치된다', () {
      const elder = 'elder', younger = 'younger';
      final l = FamilyTreeLayout(
        memberIds: const [self, p1, p2, younger, elder], // 입력순 뒤섞음
        parentRels: const [
          {'parent_id': p1, 'child_id': self},
          {'parent_id': p2, 'child_id': self},
          {'parent_id': p1, 'child_id': elder},
          {'parent_id': p2, 'child_id': elder},
          {'parent_id': p1, 'child_id': younger},
          {'parent_id': p2, 'child_id': younger},
        ],
        spouseRels: const [
          {'a_id': p1, 'b_id': p2},
        ],
        selfId: self,
        birthDates: const {
          self: '1990-12-03',
          elder: '1992-03-27',
          younger: '1995-08-08',
        },
      ).layout();
      // 형제 동일 행.
      expect(l.nodes[elder]!.y, l.nodes[younger]!.y, reason: '형제는 같은 행');
      // 연장 형제(elder 1992)가 막내(younger 1995)보다 왼쪽.
      expect(l.nodes[elder]!.x < l.nodes[younger]!.x, isTrue,
          reason: '연장 형제가 더 왼쪽');
      // 중심 본인(self)은 형제 줄의 우측(중심 하단).
      expect(l.nodes[self]!.x > l.nodes[elder]!.x, isTrue,
          reason: '중심 본인은 형제 줄 우측에 유지');
    });

    test('자식들은 생년월일 오름차순으로 배치된다', () {
      const c1 = 'c1', c2 = 'c2', c3 = 'c3';
      final l = FamilyTreeLayout(
        memberIds: const [self, spouse, c2, c1, c3], // 입력순 일부러 뒤섞음
        parentRels: const [
          {'parent_id': self, 'child_id': c1},
          {'parent_id': spouse, 'child_id': c1},
          {'parent_id': self, 'child_id': c2},
          {'parent_id': spouse, 'child_id': c2},
          {'parent_id': self, 'child_id': c3},
          {'parent_id': spouse, 'child_id': c3},
        ],
        spouseRels: const [
          {'a_id': self, 'b_id': spouse},
        ],
        selfId: self,
        birthDates: const {
          c1: '2015-01-01',
          c2: '2018-06-06',
          c3: '2020-12-31',
        },
      ).layout();
      // 출생순 c1 < c2 < c3 (입력순과 무관하게 x 오름차순).
      expect(l.nodes[c1]!.x < l.nodes[c2]!.x, isTrue);
      expect(l.nodes[c2]!.x < l.nodes[c3]!.x, isTrue);
    });

    test('생년월일 없는 형제는 맨 뒤(오른쪽)로 간다', () {
      const dated = 'dated', noDate = 'noDate';
      final l = FamilyTreeLayout(
        memberIds: const [self, p1, p2, noDate, dated],
        parentRels: const [
          {'parent_id': p1, 'child_id': self},
          {'parent_id': p2, 'child_id': self},
          {'parent_id': p1, 'child_id': noDate},
          {'parent_id': p2, 'child_id': noDate},
          {'parent_id': p1, 'child_id': dated},
          {'parent_id': p2, 'child_id': dated},
        ],
        spouseRels: const [
          {'a_id': p1, 'b_id': p2},
        ],
        selfId: self,
        // 형제 dated 만 날짜 있음, noDate 는 없음.
        birthDates: const {self: '1990-01-01', dated: '1995-01-01'},
      ).layout();
      // 날짜 있는 형제(dated)가 날짜 없는 형제(noDate)보다 왼쪽.
      expect(l.nodes[dated]!.x < l.nodes[noDate]!.x, isTrue,
          reason: '무날짜 형제는 맨 뒤');
    });
  });

  group('부부/연결선 데이터', () {
    test('spouseLinks에 중심·양가 부부 관계 모두 포함', () {
      final l = _layout();
      bool has(String a, String b) => l.spouseLinks.any((e) =>
          (e.aId == a && e.bId == b) || (e.aId == b && e.bId == a));
      expect(has(self, spouse), isTrue);
      expect(has(p1, p2), isTrue);
      expect(has(p3, p4), isTrue);
      expect(has(s1, s2), isTrue);
    });

    test('캔버스 크기가 양수', () {
      final l = _layout();
      expect(l.width > 0, isTrue);
      expect(l.height > 0, isTrue);
    });
  });
}
