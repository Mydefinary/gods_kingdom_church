// ──────────────────────────────────────────────
// family_tree_readonly_test.dart — BL-11 공유받은 가계도(읽기 전용) 진입.
//
// 검증:
//  - ownerId 지정 시 앱바 제목에 owner 이름 + "가계도", 읽기 전용 안내 표시
//  - 읽기 전용 모드에는 인물 추가 FAB가 없다
//  - 403(권한 없음/만료) → 안내 문구 표시
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_tree_screen.dart';
import 'package:church_app/features/records/records_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

final _members = [
  {'id': 'p1', 'name': '홍길동', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'c1', 'name': '홍자녀', 'gender': 'F', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
];

void main() {
  void sizeUp(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget buildOwner({
    Future<Map<String, dynamic>> Function()? treeFn,
  }) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(FakeApiClient()),
        ownerFamilyTreeProvider('u-owner').overrideWith(
          (_) async => treeFn != null
              ? await treeFn()
              : {
                  'members': _members,
                  'parent_relations': [
                    {'parent_id': 'p1', 'child_id': 'c1'}
                  ],
                  'spouse_relations': [],
                },
        ),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FamilyTreeScreen(ownerId: 'u-owner', ownerName: '홍길동'),
      ),
    );
  }

  testWidgets('읽기 전용: 앱바 제목 + 안내, FAB 없음', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(buildOwner());
    await tester.pumpAndSettle();

    expect(find.text('홍길동 가계도'), findsOneWidget);
    expect(find.textContaining('읽기 전용'), findsOneWidget);
    // 읽기 전용 모드엔 "인물 추가" FAB(extended)가 없어야 한다.
    // (줌 +/−/맞춤 버튼은 양 모드 공통 노출이므로 일반 FAB 부재로 단정하지 않는다.)
    expect(find.byType(FloatingActionButton, skipOffstage: false),
        findsNWidgets(3)); // 줌 인/아웃/맞춤만
    expect(
        find.byWidgetPredicate(
            (w) => w is FloatingActionButton && w.isExtended),
        findsNothing); // 인물 추가 FAB(extended) 없음
    expect(find.text('홍길동'), findsWidgets); // 카드 렌더
  });

  testWidgets('403 → 권한 없음 안내', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(buildOwner(
      treeFn: () async => throw ApiException(403, 'forbidden'),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('열람할 권한이 없어요'), findsOneWidget);
  });
}
