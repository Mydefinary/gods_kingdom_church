import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/billing/group_billing_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);
  const convId = 'conv-1';

  // ─── owner 할당 관리 화면 ──────────────────────────────────────

  Widget buildManager(Map<String, dynamic> data) {
    return ProviderScope(
      overrides: [
        groupAllocationsProvider(convId).overrideWith((_) async => data),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const GroupBillingScreen(conversationId: convId, title: '테스트방'),
      ),
    );
  }

  testWidgets('구독 전 — 결제 버튼 표시, 할당 입력 비활성', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildManager({
      'has_subscription': false,
      'total_quota': 0,
      'members': [
        {'user_id': 'u1', 'nickname': '홍길동', 'role': 'owner', 'quota': 0, 'used': 0},
      ],
    }));
    await tester.pumpAndSettle();

    expect(find.text('그룹 결제하기'), findsOneWidget);
    expect(find.text('멤버별 할당량 (AI비서 호출 횟수)'), findsOneWidget);
  });

  testWidgets('구독 후 — 멤버별 할당량 입력 + 저장 버튼', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildManager({
      'has_subscription': true,
      'total_quota': 1000,
      'members': [
        {'user_id': 'u1', 'nickname': '홍길동', 'role': 'owner', 'quota': 50, 'used': 3},
        {'user_id': 'u2', 'nickname': '김철수', 'role': 'member', 'quota': 30, 'used': 0},
      ],
    }));
    await tester.pumpAndSettle();

    expect(find.text('홍길동 (방장)'), findsOneWidget);
    expect(find.text('김철수'), findsOneWidget);
    // 할당량 입력 필드 2개 (멤버 수만큼)
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.widgetWithText(TextField, '할당량'), findsNWidgets(2));
    expect(find.text('할당량 저장'), findsOneWidget);
    expect(find.text('사용 3회'), findsOneWidget);
  });

  // ─── 멤버용 사용량 카드 ────────────────────────────────────────

  Widget buildCard(Map<String, dynamic> data) {
    return ProviderScope(
      overrides: [
        myAllocationProvider(convId).overrideWith((_) async => data),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: GroupUsageCard(conversationId: convId)),
      ),
    );
  }

  testWidgets('내 사용량 카드 — 진행률·남은 횟수 표시', (tester) async {
    await tester.pumpWidget(buildCard({
      'active': true,
      'quota': 10,
      'used': 4,
      'remaining': 6,
    }));
    await tester.pumpAndSettle();

    expect(find.text('내 AI비서 사용량'), findsOneWidget);
    expect(find.text('4 / 10회 사용 · 남음 6회'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('소진 시 — 안내 문구 표시', (tester) async {
    await tester.pumpWidget(buildCard({
      'active': true,
      'quota': 5,
      'used': 5,
      'remaining': 0,
    }));
    await tester.pumpAndSettle();

    expect(find.textContaining('모두 소진'), findsOneWidget);
  });

  testWidgets('할당 없음 — 요청 안내 표시', (tester) async {
    await tester.pumpWidget(buildCard({
      'active': true,
      'quota': 0,
      'used': 0,
      'remaining': 0,
    }));
    await tester.pumpAndSettle();

    expect(find.textContaining('배정된 할당량이 없어요'), findsOneWidget);
  });

  testWidgets('비활성(구독 없음) — 카드 숨김', (tester) async {
    await tester.pumpWidget(buildCard({'active': false}));
    await tester.pumpAndSettle();

    expect(find.text('내 AI비서 사용량'), findsNothing);
  });
}
