// ──────────────────────────────────────────────
// delete_account_test.dart
//
// 회원 탈퇴 동작 검증:
//  - 프로필 화면 최하단에 "회원 탈퇴" 항목이 노출된다.
//  - 탭하면 강한 확인 다이얼로그가 뜨고, "탈퇴" 글자를 입력해야 탈퇴 버튼이 활성화된다.
//  - 확정 시 DELETE /me 가 호출된다(Fake ApiClient로 검증).
//  - AuthController.deleteAccount()가 서버 삭제 성공 후 로그아웃과 동일하게
//    세션을 정리한다(토큰 삭제 + AuthState 리셋 + 세션 스코프 invalidate).
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/secure_token_store.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:church_app/core/ws/ws_client.dart';
import 'package:church_app/features/chat/chat_providers.dart';
import 'package:church_app/features/profile/settings_screen.dart';

import '../helpers/fake_api_client.dart';

/// 실제 소켓을 열지 않는 WsClient — connect/close가 no-op이라 테스트에서
/// 백오프 재접속 타이머가 남지 않는다.
class _FakeWsClient extends WsClient {
  _FakeWsClient() : super(tokenProvider: () async => null);

  @override
  Future<void> connect() async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> reconnect() async {}
}

class _ProfileFakeApi extends FakeApiClient {
  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    if (path == '/me') {
      return {
        'id': 'u1',
        'nickname': '호아',
        'email': 'a@b.com',
        'bio': '',
        'plan': 'free',
        'timezone': 'Asia/Seoul',
        'avatar_url': null,
        'avatar_original_url': null,
      };
    }
    if (path == '/conversations') return {'conversations': <dynamic>[]};
    return const {};
  }
}

Widget _buildProfile(_ProfileFakeApi api) {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(api),
      wsClientProvider.overrideWithValue(_FakeWsClient()),
    ],
    child: MaterialApp(
      theme: Krds.light(),
      locale: const Locale('ko'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const SettingsScreen(),
    ),
  );
}

ProviderContainer _container(FakeApiClient api, SecureTokenStore tokens) =>
    ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        tokenStoreProvider.overrideWithValue(tokens),
        wsClientProvider.overrideWithValue(_FakeWsClient()),
      ],
    );

void main() {
  testWidgets('프로필 최하단에 회원 탈퇴 노출 + 확인 다이얼로그 + DELETE 호출', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _ProfileFakeApi();
    await tester.pumpWidget(_buildProfile(api));
    await tester.pumpAndSettle();

    // (1) 회원 탈퇴 항목 노출.
    expect(find.text('회원 탈퇴'), findsOneWidget);

    // (2) 탭 → 강한 확인 다이얼로그.
    await tester.tap(find.text('회원 탈퇴'));
    await tester.pumpAndSettle();
    expect(find.text('정말 탈퇴하시겠어요?'), findsOneWidget);
    expect(find.textContaining('영구 삭제'), findsWidgets);

    // (3) "탈퇴" 입력 전에는 탈퇴 버튼이 비활성(눌러도 DELETE 미발생).
    final deleteButton = find.widgetWithText(FilledButton, '탈퇴');
    expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);

    // (4) "탈퇴" 입력 → 버튼 활성화.
    await tester.enterText(find.byType(TextField), '탈퇴');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(deleteButton).onPressed, isNotNull);

    // (5) 탈퇴 확정 → DELETE /me 호출.
    // (성공 후 SnackBar 타이머가 살아있어 pumpAndSettle은 타임아웃하므로 bounded pump.)
    await tester.tap(deleteButton);
    await tester.pump(); // 다이얼로그 pop + deleteAccount 시작
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.deletedPaths, contains('/me'));
  });

  testWidgets('확인 다이얼로그에서 취소하면 DELETE 미호출', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _ProfileFakeApi();
    await tester.pumpWidget(_buildProfile(api));
    await tester.pumpAndSettle();

    await tester.tap(find.text('회원 탈퇴'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '취소'));
    await tester.pumpAndSettle();

    expect(find.text('정말 탈퇴하시겠어요?'), findsNothing);
    expect(api.deletedPaths, isEmpty);
  });

  test('deleteAccount() 시 DELETE /me 호출 + 세션 완전 정리', () async {
    // 이전 세션 토큰이 보안 저장소에 있다고 가정.
    final backend = InMemoryTokenBackend();
    final tokens = SecureTokenStore(backend: backend);
    await tokens.write(access: 'old-access', refresh: 'old-refresh');

    final api = _ProfileFakeApi()
      ..accessToken = 'old-access'
      ..refreshToken = 'old-refresh';

    final container = _container(api, tokens);
    addTearDown(container.dispose);

    // 이전 계정 대화목록 캐시를 채워둔다.
    await container.read(conversationsProvider.future);
    expect(container.read(conversationsProvider).hasValue, isTrue);

    // 탈퇴 — 서버 삭제 후 세션 정리.
    await container.read(authProvider.notifier).deleteAccount();

    // (a) DELETE /me 가 서버로 전송됨.
    expect(api.deletedPaths, contains('/me'));

    // (b) 토큰이 ApiClient·보안 저장소에서 모두 제거됨(로그아웃과 동일).
    expect(api.accessToken, isNull);
    expect(api.refreshToken, isNull);
    final stored = await tokens.read();
    expect(stored.access, isNull);
    expect(stored.refresh, isNull);

    // (c) AuthState가 비로그인으로 리셋.
    final auth = container.read(authProvider);
    expect(auth.loggedIn, isFalse);
    expect(auth.userId, isNull);
    expect(auth.loading, isFalse);

    // (d) 세션 스코프 프로바이더(대화목록) 무효화.
    expect(container.read(conversationsProvider).isLoading, isTrue);
  });

  test('서버 삭제 실패 시 세션은 유지(토큰 그대로, 예외 전파)', () async {
    final backend = InMemoryTokenBackend();
    final tokens = SecureTokenStore(backend: backend);
    await tokens.write(access: 'old-access', refresh: 'old-refresh');

    // DELETE 시 예외를 던지는 Fake.
    final api = _FailingDeleteApi()
      ..accessToken = 'old-access'
      ..refreshToken = 'old-refresh';

    final container = _container(api, tokens);
    addTearDown(container.dispose);

    await expectLater(
      container.read(authProvider.notifier).deleteAccount(),
      throwsA(isA<Exception>()),
    );

    // 삭제 실패 → 토큰·상태는 그대로(로그아웃되지 않음).
    expect(api.accessToken, 'old-access');
    final stored = await tokens.read();
    expect(stored.access, 'old-access');
  });
}

/// DELETE 호출 시 예외를 던지는 Fake — 서버 삭제 실패 경로 검증용.
class _FailingDeleteApi extends _ProfileFakeApi {
  @override
  Future<Map<String, dynamic>> delete(String path) async {
    throw Exception('server error');
  }
}
