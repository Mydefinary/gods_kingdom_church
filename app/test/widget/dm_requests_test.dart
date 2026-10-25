import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/contacts/dm_request_providers.dart';
import 'package:church_app/features/contacts/dm_requests_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  void sizeUp(WidgetTester tester) {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  Widget build({
    List<Map<String, dynamic>> incoming = const [],
    List<Map<String, dynamic>> outgoing = const [],
  }) {
    return ProviderScope(
      overrides: [
        incomingRequestsProvider.overrideWith((_) async => incoming),
        outgoingRequestsProvider.overrideWith((_) async => outgoing),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const DmRequestsScreen(),
      ),
    );
  }

  testWidgets('받은 요청 탭 + 빈 안내', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('대화 요청'), findsOneWidget);
    expect(find.text('받은 요청'), findsOneWidget);
    expect(find.text('보낸 요청'), findsOneWidget);
    expect(find.textContaining('받은 대화 요청이 없어요'), findsOneWidget);
  });

  testWidgets('받은 요청 항목에 수락/거절 표시', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(incoming: [
      {
        'id': 'r1',
        'requester_id': 'u1',
        'status': 'pending',
        'message': '안녕하세요!',
        'other': {'id': 'u1', 'nickname': '김유신', 'email': 'k@test.com'},
      },
    ]));
    await tester.pumpAndSettle();
    expect(find.text('김유신'), findsOneWidget);
    expect(find.text('안녕하세요!'), findsOneWidget);
    expect(find.text('수락'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
  });

  testWidgets('받은 요청 항목에 자기소개(intro) 표시 (IMP-32)', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(incoming: [
      {
        'id': 'r3',
        'requester_id': 'u3',
        'status': 'pending',
        'intro': '같은 동호회 OOO',
        'other': {'id': 'u3', 'nickname': '강감찬', 'email': 'g@test.com'},
      },
    ]));
    await tester.pumpAndSettle();
    expect(find.text('강감찬'), findsOneWidget);
    expect(find.text('"같은 동호회 OOO"'), findsOneWidget);
  });

  testWidgets('받은 요청 항목 더보기 메뉴에 차단 (BL-26)', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(incoming: [
      {
        'id': 'r4',
        'requester_id': 'u4',
        'status': 'pending',
        'other': {'id': 'u4', 'nickname': '을지문덕'},
      },
    ]));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('차단'), findsOneWidget);
  });

  testWidgets('보낸 요청 탭 → 대기 중 + 철회 버튼', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(outgoing: [
      {
        'id': 'r2',
        'target_id': 'u2',
        'status': 'pending',
        'other': {'id': 'u2', 'nickname': '이순신'},
      },
    ]));
    await tester.pumpAndSettle();

    await tester.tap(find.text('보낸 요청'));
    await tester.pumpAndSettle();

    expect(find.text('이순신'), findsOneWidget);
    expect(find.text('대기 중'), findsOneWidget);
    expect(find.text('철회'), findsOneWidget);
  });
}
