import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistants/assistant_directory_screen.dart';
import 'package:church_app/features/contacts/group_members_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

void main() {
  const bigScreen = Size(800, 1400);
  const convId = 'conv-1';

  final humanMembers = [
    {'user_id': 'u1', 'nickname': '홍길동', 'is_bot': false, 'role': 'owner'},
    {'user_id': 'u2', 'nickname': '김철수', 'is_bot': false, 'role': 'member'},
  ];

  final membersWithBot = [
    ...humanMembers,
    {
      'user_id': 'bot-health',
      'nickname': '건강 비서',
      'is_bot': true,
      'role': 'assistant',
      'assistant_key': 'health',
    },
  ];

  final fakeAssistants = [
    {
      'key': 'health',
      'name': '건강 비서',
      'emoji': '🩺',
      'description': '건강 기록을 도와줘요',
      'is_main': false,
    },
  ];

  Widget buildWidget({
    required List<Map<String, dynamic>> members,
    ApiClient? api,
  }) {
    return ProviderScope(
      overrides: [
        groupMembersProvider(convId).overrideWith((_) async => members),
        assistantsProvider.overrideWith((_) async => fakeAssistants),
        if (api != null) apiClientProvider.overrideWithValue(api),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const GroupMembersScreen(conversationId: convId, title: '테스트방'),
      ),
    );
  }

  testWidgets('사람 멤버 목록 표시 + 비서 초대 FAB', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(members: humanMembers));
    await tester.pumpAndSettle();

    expect(find.text('홍길동 (방장)'), findsOneWidget);
    expect(find.text('김철수'), findsOneWidget);
    expect(find.text('비서 초대'), findsOneWidget);
  });

  testWidgets('봇 멤버는 비서 섹션에 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(members: membersWithBot));
    await tester.pumpAndSettle();

    expect(find.text('건강 비서'), findsOneWidget);
    expect(find.text('비서'), findsOneWidget);
  });

  testWidgets('무료 사용자 비서 추가 시도 → 403 → 업그레이드 안내 다이얼로그', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = FakeApiClient(router: (path) {
      if (path.contains('/assistants')) {
        throw ApiException(403, 'AI비서 추가는 유료 구독에서 이용할 수 있어요.');
      }
      return {};
    });

    await tester.pumpWidget(buildWidget(members: humanMembers, api: api));
    await tester.pumpAndSettle();

    // 비서 초대 FAB → 비서 선택 시트
    await tester.tap(find.text('비서 초대'));
    await tester.pumpAndSettle();

    // 시트에서 건강 비서 선택
    await tester.tap(find.text('건강 비서').last);
    await tester.pumpAndSettle();

    // 업그레이드 안내 다이얼로그
    expect(find.text('AI비서 추가는 유료 기능이에요'), findsOneWidget);
    expect(find.text('요금제 보기'), findsOneWidget);
    expect(find.text('나중에'), findsOneWidget);
  });
}
