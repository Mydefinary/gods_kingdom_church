// ──────────────────────────────────────────────
// family_share_test.dart — BL-11 가계도 열람 공유 UI 위젯 테스트.
//
// 검증:
//  - 3개 탭(받은 신청·보낸 신청·공유받은 가계도) 렌더 + 빈 상태 안내
//  - 받은 신청 승인 → POST /family/shares/{id}/approve
//  - 보낸 신청 상태 배지 + 철회 → DELETE /family/shares/{id}
//  - 공유받은 가계도 항목 표시(열람 진입점)
//  - 신청 보내기 시트: 이메일 검색 → 선택 → POST /family/shares (owner_user_id, permission)
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_share_providers.dart';
import 'package:church_app/features/records/family_share_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

void main() {
  const bigScreen = Size(900, 1600);

  void sizeUp(WidgetTester tester) {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget build({
    FakeApiClient? api,
    List<Map<String, dynamic>> incoming = const [],
    List<Map<String, dynamic>> outgoing = const [],
    List<Map<String, dynamic>> granted = const [],
  }) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api ?? FakeApiClient()),
        incomingSharesProvider.overrideWith((_) async => incoming),
        outgoingSharesProvider.overrideWith((_) async => outgoing),
        grantedOwnersProvider.overrideWith((_) async => granted),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FamilyShareScreen(),
      ),
    );
  }

  testWidgets('3개 탭 + 받은 신청 빈 안내', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('가계도 공유'), findsOneWidget);
    expect(find.text('받은 신청'), findsOneWidget);
    expect(find.text('보낸 신청'), findsOneWidget);
    expect(find.text('공유받은 가계도'), findsOneWidget);
    expect(find.textContaining('받은 열람 신청이 없어요'), findsOneWidget);
  });

  testWidgets('받은 신청 승인 → approve POST', (tester) async {
    sizeUp(tester);
    final api = FakeApiClient(routes: const {
      '/family/shares/g1/approve': {'grant_id': 'g1', 'status': 'approved'},
    });
    await tester.pumpWidget(build(api: api, incoming: [
      {
        'grant_id': 'g1',
        'status': 'requested',
        'grantee': {'user_id': 'u1', 'nickname': '김유신', 'email': 'k@test.com'},
      },
    ]));
    await tester.pumpAndSettle();
    expect(find.text('김유신'), findsOneWidget);
    expect(find.text('승인'), findsOneWidget);

    await tester.tap(find.text('승인'));
    await tester.pumpAndSettle();
    expect(api.lastPostPath, '/family/shares/g1/approve');
  });

  testWidgets('보낸 신청 탭 → 상태 배지 + 철회 DELETE', (tester) async {
    sizeUp(tester);
    final api = FakeApiClient();
    await tester.pumpWidget(build(api: api, outgoing: [
      {
        'grant_id': 'g2',
        'status': 'requested',
        'owner': {'user_id': 'u2', 'nickname': '이순신', 'email': 'l@test.com'},
      },
    ]));
    await tester.pumpAndSettle();

    await tester.tap(find.text('보낸 신청'));
    await tester.pumpAndSettle();

    expect(find.text('이순신'), findsOneWidget);
    expect(find.text('요청됨'), findsOneWidget);
    expect(find.text('철회'), findsOneWidget);

    await tester.tap(find.text('철회'));
    await tester.pumpAndSettle();
    expect(api.deletedPaths, contains('/family/shares/g2'));
  });

  testWidgets('공유받은 가계도 탭 → owner 항목(열람 진입점) 표시', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(granted: [
      {
        'grant_id': 'g3',
        'status': 'approved',
        'owner': {'user_id': 'u3', 'nickname': '강감찬', 'email': 'g@test.com'},
      },
    ]));
    await tester.pumpAndSettle();

    await tester.tap(find.text('공유받은 가계도'));
    await tester.pumpAndSettle();

    expect(find.text('강감찬 님의 가계도'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
  });

  testWidgets('신청 보내기 시트: 이메일 검색 → 선택 → shares POST', (tester) async {
    sizeUp(tester);
    final api = FakeApiClient(routes: const {
      '/users/search': {
        'users': [
          {'id': 'u9', 'nickname': '신사임당', 'email': 'sin@test.com'},
        ],
      },
      '/family/shares': {'grant_id': 'g9', 'status': 'requested'},
    });
    await tester.pumpWidget(build(api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.person_add_alt));
    await tester.pumpAndSettle();
    expect(find.text('가계도 열람 신청'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'sin@test.com');
    // 디바운스(350ms) 경과 대기.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('신사임당'), findsOneWidget);
    await tester.tap(find.text('신청'));
    await tester.pumpAndSettle();

    expect(api.lastPostPath, '/family/shares');
    expect(api.lastPostBody?['owner_user_id'], 'u9');
    expect(api.lastPostBody?['permission'], 'view');
  });
}
