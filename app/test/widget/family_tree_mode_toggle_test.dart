// family_tree_mode_toggle_test.dart
//
// 가계도 레이아웃 모드(부부형/족보형) 토글 + 영속(shared_preferences) 검증.
//
// 검증:
//  - 모드 provider 영속: prefs 'couple'↔'lineage' 저장/복원, 기본값 couple.
//  - AppBar SegmentedButton 토글 → 모드 전환 + prefs 저장.
//  - 두 모드 모두 같은 카드 렌더(_PersonBox: 이름·(나)·성별 도형)를 재사용.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_tree_layout.dart';
import 'package:church_app/features/records/family_tree_screen.dart';
import 'package:church_app/features/records/records_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

final _members = [
  {'id': 'p1', 'name': '김홍재', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'p2', 'name': '강정화', 'gender': 'F', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'p3', 'name': '이남승', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'c1', 'name': '호야', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': true, 'photo_url': null},
  {'id': 'c2', 'name': '이선경', 'gender': 'F', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
];
final _parentRels = [
  {'parent_id': 'p1', 'child_id': 'c1'},
  {'parent_id': 'p2', 'child_id': 'c1'},
  {'parent_id': 'p3', 'child_id': 'c2'},
];
final _spouseRels = [
  {'a_id': 'p1', 'b_id': 'p2'},
  {'a_id': 'c1', 'b_id': 'c2'},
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
      locale: const Locale('ko'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const FamilyTreeScreen(),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('모드 provider 영속', () {
    test('기본값은 couple', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // build()는 동기 couple 반환 후 비동기 _load(빈 prefs → couple 유지).
      expect(container.read(familyTreeLayoutModeProvider),
          FamilyTreeLayoutMode.couple);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(familyTreeLayoutModeProvider),
          FamilyTreeLayoutMode.couple);
    });

    test('저장된 lineage가 복원된다', () async {
      SharedPreferences.setMockInitialValues(
          {familyTreeLayoutModeKey: 'lineage'});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // provider를 살려두고(리스너) 비동기 _load 완료 대기.
      final sub = container.listen(familyTreeLayoutModeProvider, (_, __) {});
      addTearDown(sub.close);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(familyTreeLayoutModeProvider),
          FamilyTreeLayoutMode.lineage);
    });

    test('setMode가 prefs에 저장한다 (couple↔lineage)', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(familyTreeLayoutModeProvider.notifier);

      await notifier.setMode(FamilyTreeLayoutMode.lineage);
      expect(container.read(familyTreeLayoutModeProvider),
          FamilyTreeLayoutMode.lineage);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(familyTreeLayoutModeKey), 'lineage');

      await notifier.setMode(FamilyTreeLayoutMode.couple);
      expect(prefs.getString(familyTreeLayoutModeKey), 'couple');
    });
  });

  group('토글 UI + 공통 카드 렌더', () {
    testWidgets('부부형은 양가 부모 표시, 족보형은 배우자 부모 제외', (tester) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_buildScreen());
      await tester.pumpAndSettle();

      // 부부형(기본): 모든 인물 카드 + 본인 (나). 양가 부모(이남승) 표시.
      expect(find.text('호야 (나)'), findsOneWidget);
      expect(find.text('이남승'), findsOneWidget); // 배우자 부모 — 부부형엔 있음
      expect(find.text('이선경'), findsOneWidget);
      final coupleBoxes =
          tester.widgetList(find.byType(GestureDetector)).length;

      // 족보형으로 전환.
      await tester.tap(find.text('족보형'));
      await tester.pumpAndSettle();

      // 같은 _PersonBox 렌더 재사용 — 단, 족보형은 배우자 부모(이남승) 제외.
      expect(find.text('호야 (나)'), findsOneWidget);
      expect(find.text('이선경'), findsOneWidget); // 배우자 본인은 옆에 유지
      expect(find.text('이남승'), findsNothing,
          reason: '족보형은 배우자(이선경) 부모를 트리에서 제외');
      final lineageBoxes =
          tester.widgetList(find.byType(GestureDetector)).length;
      expect(lineageBoxes, coupleBoxes - 1,
          reason: '족보형은 부부형보다 배우자 부모(이남승) 1명만큼 카드가 적음');
    });

    testWidgets('족보형 전환 후 카드 탭 → 편집 시트(공통) 동작', (tester) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_buildScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.text('족보형'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('호야 (나)'));
      await tester.pumpAndSettle();

      expect(find.text('배우자 추가'), findsOneWidget);
      expect(find.text('부모 추가'), findsOneWidget);
    });
  });
}
