import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_screen.dart';
import 'package:church_app/features/records/records_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  final fakeMember1 = {
    'id': 'm1',
    'name': '홍길동',
    'gender': 'M',
    'birth_date': '1980-05-10',
    'birth_calendar': 'solar',
    'is_self': true,
  };
  final fakeMember2 = {
    'id': 'm2',
    'name': '홍영희',
    'gender': 'F',
    'birth_date': '1982-08-20',
    'birth_calendar': 'lunar',
    'is_self': false,
  };

  final fakeTree = {
    'members': [fakeMember1, fakeMember2],
    'parent_relations': [],
    'spouse_relations': [
      {'a_id': 'm1', 'b_id': 'm2'},
    ],
  };

  final fakeBirthdays = [
    {
      'name': '홍영희',
      'next_date': '2026-08-20',
      'birth_calendar': 'lunar',
      'days_until': 61,
      'age': 44,
    },
  ];

  Widget buildWidget({
    Map<String, dynamic>? tree,
    List<Map<String, dynamic>>? birthdays,
  }) {
    return ProviderScope(
      overrides: [
        familyTreeProvider.overrideWith((_) async => tree ?? fakeTree),
        upcomingBirthdaysProvider.overrideWith((_) async => birthdays ?? fakeBirthdays),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FamilyScreen(),
      ),
    );
  }

  testWidgets('구성원 이름 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    // 홍길동은 ListTile title "홍길동 (나)" 에서만 나타남
    expect(find.textContaining('홍길동'), findsAtLeastNWidgets(1));
    // 홍영희는 ListTile + 생일 카드에서 복수 표시될 수 있음
    expect(find.textContaining('홍영희'), findsAtLeastNWidgets(1));
  });

  testWidgets('구성원 수 표시 — "2명"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.textContaining('2명'), findsOneWidget);
  });

  testWidgets('나 자신에 "(나)" 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.textContaining('(나)'), findsOneWidget);
  });

  testWidgets('다가오는 생일 카드 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.textContaining('다가오는 생일'), findsOneWidget);
    expect(find.textContaining('D-61'), findsOneWidget);
  });

  testWidgets('빈 가족 목록 → 안내 메시지 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final emptyTree = {
      'members': [],
      'parent_relations': [],
      'spouse_relations': [],
    };

    await tester.pumpWidget(buildWidget(tree: emptyTree, birthdays: []));
    await tester.pumpAndSettle();

    expect(find.textContaining('등록된 가족이 없어요'), findsOneWidget);
  });

  testWidgets('AppBar 제목 "가족 · 가계도"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('가족 · 가계도'), findsOneWidget);
  });
}
