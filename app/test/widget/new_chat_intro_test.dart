import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/contacts/new_chat_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

void main() {
  const bigScreen = Size(800, 1400);

  void sizeUp(WidgetTester tester) {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  // allow_all_dm=false 사용자 1명을 검색 결과로 돌려주는 Fake.
  FakeApiClient fakeApi() => FakeApiClient(
        router: (path) {
          if (path == '/users/search') {
            return {
              'users': [
                {
                  'id': 'u9',
                  'nickname': '검색결과유저',
                  'email': 'found@test.com',
                  'allow_all_dm': false,
                },
              ],
            };
          }
          if (path == '/dm-requests') {
            return {'status': 'pending', 'request_id': 'r1'};
          }
          return {};
        },
      );

  Future<void> openRequestSheet(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).first, 'found@test.com');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('요청'));
    await tester.pumpAndSettle();
  }

  testWidgets('요청 → 자기소개 입력 시트(20자 제한) 표시', (tester) async {
    sizeUp(tester);
    final api = fakeApi();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        contactsProvider.overrideWith((_) async => const []),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const NewChatScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    await openRequestSheet(tester);

    expect(find.text('검색결과유저 님에게 대화 요청'), findsOneWidget);
    // 자기소개 입력 필드(20자 제한).
    final introField = tester.widget<TextField>(
      find.widgetWithText(TextField, '예: 같은 동호회 OOO입니다'),
    );
    expect(introField.maxLength, 20);
  });

  testWidgets('자기소개 입력 후 요청 보내기 → /dm-requests에 intro 전달', (tester) async {
    sizeUp(tester);
    final api = fakeApi();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        contactsProvider.overrideWith((_) async => const []),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const NewChatScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    await openRequestSheet(tester);

    await tester.enterText(
      find.widgetWithText(TextField, '예: 같은 동호회 OOO입니다'),
      '같은 동호회 OOO',
    );
    await tester.tap(find.text('요청 보내기'));
    await tester.pumpAndSettle();

    expect(api.lastPostPath, '/dm-requests');
    expect(api.lastPostBody?['target_id'], 'u9');
    expect(api.lastPostBody?['intro'], '같은 동호회 OOO');
  });
}
