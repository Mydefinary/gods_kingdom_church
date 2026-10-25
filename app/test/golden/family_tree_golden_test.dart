// ──────────────────────────────────────────────
// family_tree_golden_test.dart
//
// 가계도 화면을 실제 위젯으로 렌더해 golden PNG를 생성한다.
// 사람이 docs/가계도.drawio 예시 그림과 시각 비교할 수 있게 한다.
//
//  - 부부형(couple)  → goldens/family_tree_couple.png
//  - 족보형(lineage) → goldens/family_tree_lineage.png
//
// 샘플 데이터(docs/가계도.drawio 기준):
//   김홍재(M)·강정화(F) — 부부
//   이남승(M)·박정미(F) — 부부
//   김호수(M)·최예진(F) — 부부
//   김호아(M, is_self="호야")·이선경(F) — 부부 (중심)
//   부모-자식:
//     김홍재·강정화 → 김호수, 김호아
//     이남승·박정미 → 이선경, 이선우, 이도영
//
// 좌우 배치 가시화용:
//   * 나의 형제 = 김호수(b1) → 나(호야)의 왼쪽 바깥.
//   * 배우자 형제 = 이선우(b3)·이도영(b4) → 배우자(이선경)의 오른쪽 바깥.
//   즉 [김호수 … 호야 — 이선경 … 이선우·이도영] 좌우 순서가 보인다.
//
// 모드 전환은 shared_preferences mock 초기값으로 결정한다
// (family_tree_mode_toggle_test.dart의 영속 패턴 재사용).
//
// 폰트(Pretendard) 미로딩으로 한글이 네모(tofu)로 나와도 무방 —
// 레이아웃/도형/연결선 확인이 목적. golden이라 CI 깨짐 방지 위해
// test/golden 별도 디렉터리에 둔다.
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_tree_screen.dart';
import 'package:church_app/features/records/records_providers.dart';

import '../helpers/fake_api_client.dart';

// ── 샘플 데이터 (예시 그림과 동일) ──────────────────
final _members = [
  // 본인 부모
  {'id': 'p1', 'name': '김홍재', 'gender': 'M', 'birth_date': '1963-10-16',
    'birth_calendar': 'lunar', 'is_self': false, 'photo_url': null},
  {'id': 'p2', 'name': '강정화', 'gender': 'F', 'birth_date': '1967-09-15',
    'birth_calendar': 'lunar', 'is_self': false, 'photo_url': null},
  // 배우자 부모
  {'id': 'p3', 'name': '이남승', 'gender': 'M', 'birth_date': '1965-04-22',
    'birth_calendar': 'lunar', 'is_self': false, 'photo_url': null},
  {'id': 'p4', 'name': '박정미', 'gender': 'F', 'birth_date': '1968-07-30',
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  // 동생(본인 형제)과 그 배우자 — 호야(1990)보다 어림(1992).
  {'id': 'b1', 'name': '김호수', 'gender': 'M', 'birth_date': '1992-03-27',
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'b2', 'name': '최예진', 'gender': 'F', 'birth_date': '1989-06-18',
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  // 배우자(이선경)의 형제 — 오른쪽 바깥에 배치, 내부는 생년월일 오름차순.
  {'id': 'b3', 'name': '이선우', 'gender': 'M', 'birth_date': '1991-02-14',
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'b4', 'name': '이도영', 'gender': 'M', 'birth_date': '1997-11-09',
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  // 중심 부부
  {'id': 's1', 'name': '호야', 'gender': 'M', 'birth_date': '1990-12-03',
    'birth_calendar': 'solar', 'is_self': true, 'photo_url': null},
  {'id': 's2', 'name': '이선경', 'gender': 'F', 'birth_date': '1994-12-05',
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
];

final _parentRels = [
  // 김홍재·강정화 → 김호수, 호야
  {'parent_id': 'p1', 'child_id': 'b1'},
  {'parent_id': 'p2', 'child_id': 'b1'},
  {'parent_id': 'p1', 'child_id': 's1'},
  {'parent_id': 'p2', 'child_id': 's1'},
  // 이남승·박정미 → 이선경, 이선우, 이도영
  {'parent_id': 'p3', 'child_id': 's2'},
  {'parent_id': 'p4', 'child_id': 's2'},
  {'parent_id': 'p3', 'child_id': 'b3'},
  {'parent_id': 'p4', 'child_id': 'b3'},
  {'parent_id': 'p3', 'child_id': 'b4'},
  {'parent_id': 'p4', 'child_id': 'b4'},
];

final _spouseRels = [
  {'a_id': 'p1', 'b_id': 'p2'}, // 김홍재·강정화
  {'a_id': 'p3', 'b_id': 'p4'}, // 이남승·박정미
  {'a_id': 'b1', 'b_id': 'b2'}, // 김호수·최예진
  {'a_id': 's1', 'b_id': 's2'}, // 호야·이선경 (중심)
];

Map<String, dynamic> get _tree => {
      'members': _members,
      'parent_relations': _parentRels,
      'spouse_relations': _spouseRels,
    };

Widget _buildScreen() {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(FakeApiClient()),
      familyTreeProvider.overrideWith((_) async => _tree),
      upcomingBirthdaysProvider.overrideWith((_) async => []),
    ],
    child: MaterialApp(
      theme: Krds.light(),
      home: const FamilyTreeScreen(),
    ),
  );
}

void main() {
  Future<void> pumpAt(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen());
    // familyTree(future) + 레이아웃 모드 _load(async prefs) + InteractiveViewer fit.
    await tester.pumpAndSettle();
  }

  testWidgets('부부형(couple) golden', (tester) async {
    SharedPreferences.setMockInitialValues(
        {familyTreeLayoutModeKey: 'couple'});

    await pumpAt(tester);

    await expectLater(
      find.byType(FamilyTreeScreen),
      matchesGoldenFile('goldens/family_tree_couple.png'),
    );
  });

  testWidgets('족보형(lineage) golden', (tester) async {
    SharedPreferences.setMockInitialValues(
        {familyTreeLayoutModeKey: 'lineage'});

    await pumpAt(tester);

    await expectLater(
      find.byType(FamilyTreeScreen),
      matchesGoldenFile('goldens/family_tree_lineage.png'),
    );
  });
}
