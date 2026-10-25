import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/contacts/new_chat_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1400);

  final fakeContacts = [
    {
      'user_id': 'u1',
      'nickname': '이순신',
      'alias': null,
      'email': 'lee@test.com',
    },
    {
      'user_id': 'u2',
      'nickname': '김유신',
      'alias': '유신',
      'email': 'kim@test.com',
    },
  ];

  Widget buildWidget({List<Map<String, dynamic>>? contacts}) {
    return ProviderScope(
      overrides: [
        contactsProvider.overrideWith((_) async => contacts ?? fakeContacts),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const NewChatScreen(),
      ),
    );
  }

  testWidgets('연락처 닉네임 목록 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('이순신'), findsOneWidget);
    // alias '유신'이 우선 표시
    expect(find.text('유신'), findsOneWidget);
  });

  testWidgets('"새 그룹" 타일 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('새 그룹'), findsOneWidget);
  });

  testWidgets('연락처 이메일 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('lee@test.com'), findsOneWidget);
    expect(find.text('kim@test.com'), findsOneWidget);
  });

  testWidgets('빈 연락처 → 안내 문구 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(contacts: []));
    await tester.pumpAndSettle();

    expect(find.textContaining('연락처가 없어요'), findsOneWidget);
  });

  testWidgets('검색 필드 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    // 검색 키를 이메일 전용으로 변경 → 아이콘도 @ 아이콘으로
    expect(find.byIcon(Icons.alternate_email), findsOneWidget);
  });

  testWidgets('AppBar 제목 "새 채팅"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('새 채팅'), findsOneWidget);
  });
}
