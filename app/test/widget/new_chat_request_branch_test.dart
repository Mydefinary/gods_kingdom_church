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

  // 검색 결과에 allow_all_dm 값을 섞어 반환하는 Fake.
  FakeApiClient fakeApi(bool allowAll) => FakeApiClient(
        router: (path) {
          if (path == '/users/search') {
            return {
              'users': [
                {
                  'id': 'u9',
                  'nickname': '검색결과유저',
                  'email': 'found@test.com',
                  'allow_all_dm': allowAll,
                },
              ],
            };
          }
          return {};
        },
      );

  Widget build(bool allowAll) => ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(fakeApi(allowAll)),
          contactsProvider.overrideWith((_) async => const []),
        ],
        child: MaterialApp(
          theme: Krds.light(),
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const NewChatScreen(),
        ),
      );

  testWidgets('상대 allow_all_dm=false → 버튼 라벨 "요청"', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(false));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'found@test.com');
    // 디바운스(350ms) 경과 후 검색 실행.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('검색결과유저'), findsOneWidget);
    expect(find.text('요청'), findsOneWidget);
    expect(find.text('대화'), findsNothing);
  });

  testWidgets('상대 allow_all_dm=true → 버튼 라벨 "대화"', (tester) async {
    sizeUp(tester);
    await tester.pumpWidget(build(true));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'found@test.com');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('검색결과유저'), findsOneWidget);
    expect(find.text('대화'), findsOneWidget);
    expect(find.text('요청'), findsNothing);
  });
}
