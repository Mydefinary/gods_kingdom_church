// ──────────────────────────────────────────────
// family_tree_dialog_test.dart
//
// _AddMemberSheet 및 _RelationAddSheet의 성별/생일 필드 렌더 테스트.
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_tree_screen.dart';
import 'package:church_app/features/records/records_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

// ──────────────────────────────────────────────
// 헬퍼: 빈 가족 트리를 통해 FAB → AddMemberSheet 진입
// ──────────────────────────────────────────────
Widget _buildEmptyTreeScreen() {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(FakeApiClient()),
      familyTreeProvider.overrideWith((_) async => {
            'members': [],
            'parent_relations': [],
            'spouse_relations': [],
          }),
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

// ──────────────────────────────────────────────
// 헬퍼: 멤버 1명 트리 → 카드 탭 → 액션시트 → 자녀/배우자 추가
// ──────────────────────────────────────────────
final _singleMember = [
  {
    'id': 'm1',
    'name': '테스트인물',
    'gender': 'M',
    'birth_date': null,
    'birth_calendar': 'solar',
    'is_self': true,
    'photo_url': null,
  }
];

Widget _buildSingleMemberScreen() {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(FakeApiClient(
        routes: {'/family/members': {}},
        router: (path) {
          if (path.startsWith('/family/members')) return {'id': 'new1'};
          if (path.startsWith('/family/relations')) return {};
          return {};
        },
      )),
      familyTreeProvider.overrideWith((_) async => {
            'members': _singleMember,
            'parent_relations': [],
            'spouse_relations': [],
          }),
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
  // ────────────────────────────────────────────
  // 1. _AddMemberSheet — 성별·생일 필드 렌더
  // ────────────────────────────────────────────
  testWidgets('add_member_dialog_has_gender_birthday_fields', (tester) async {
    await tester.pumpWidget(_buildEmptyTreeScreen());
    await tester.pumpAndSettle();

    // FAB "인물 추가" 탭 (FloatingActionButton.extended)
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    // 성별 ChoiceChip
    expect(find.text('남'), findsOneWidget);
    expect(find.text('여'), findsOneWidget);

    // 생일 TextField
    expect(find.widgetWithText(TextField, '생일 (YYYY-MM-DD)'), findsOneWidget);

    // 양력/음력 SegmentedButton
    expect(find.text('양력'), findsOneWidget);
    expect(find.text('음력'), findsOneWidget);
  });

  // ────────────────────────────────────────────
  // 2. _AddMemberSheet — 이름만 입력 후 제출(생일 빈값 허용)
  // ────────────────────────────────────────────
  testWidgets('add_member_dialog_empty_birthdate_submit_works', (tester) async {
    await tester.pumpWidget(_buildEmptyTreeScreen());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    // 이름 입력
    await tester.enterText(find.byType(TextField).first, '홍길동');

    // 생일은 비워 두고 추가 버튼 탭
    await tester.tap(find.widgetWithText(FilledButton, '추가'));
    await tester.pumpAndSettle();

    // 에러 스낵바 없이 시트가 닫혀야 함 (다이얼로그가 사라진다)
    expect(find.widgetWithText(FilledButton, '추가'), findsNothing);
  });

  // ────────────────────────────────────────────
  // 3. _RelationAddSheet "새 인물" 모드 — 생일 필드 렌더
  // ────────────────────────────────────────────
  testWidgets('relation_add_new_member_has_birthday_fields', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildSingleMemberScreen());
    await tester.pumpAndSettle();

    // 카드 탭 → 액션시트
    await tester.tap(find.text('테스트인물 (나)'));
    await tester.pumpAndSettle();

    // 자녀 추가 선택
    await tester.tap(find.text('자녀 추가'));
    await tester.pumpAndSettle();

    // 기본 "새 인물" 모드에서 생일 필드가 보여야 함
    expect(find.widgetWithText(TextField, '생일 (YYYY-MM-DD)'), findsOneWidget);
    expect(find.text('양력'), findsOneWidget);
    expect(find.text('음력'), findsOneWidget);
  });
}
