// ──────────────────────────────────────────────
// logout_test.dart
//
// 로그아웃 동작 검증:
//  - 프로필 화면에 로그아웃 항목이 노출되고, 탭하면 확인 다이얼로그가 뜬다.
//  - AuthController.logout()이 이전 계정 상태를 즉시 정리한다
//    (토큰 삭제 + AuthState 리셋 + 세션 스코프 프로바이더 invalidate).
//    → 다른 계정으로 로그인 시 이전 사용자 정보가 남지 않는 stale 버그 방지.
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

Widget _buildProfile() {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(_ProfileFakeApi()),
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
  testWidgets('프로필 화면에 로그아웃 항목 노출 + 탭 시 확인 다이얼로그', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildProfile());
    await tester.pumpAndSettle();

    // 로그아웃 항목(ListTile) 노출.
    expect(find.text('로그아웃'), findsOneWidget);

    await tester.tap(find.text('로그아웃'));
    await tester.pumpAndSettle();

    // 확인 다이얼로그.
    expect(find.text('로그아웃할까요?'), findsOneWidget);
    expect(find.text('취소'), findsOneWidget);
  });

  test('logout() 시 토큰 삭제 + AuthState 리셋 + 대화목록 무효화', () async {
    // 보안 토큰 저장소(in-memory)에 이전 세션 토큰이 있다고 가정.
    final backend = InMemoryTokenBackend();
    final tokens = SecureTokenStore(backend: backend);
    await tokens.write(access: 'old-access', refresh: 'old-refresh');

    final api = _ProfileFakeApi()
      ..accessToken = 'old-access'
      ..refreshToken = 'old-refresh';

    final container = _container(api, tokens);
    addTearDown(container.dispose);

    // 이전 계정의 대화목록을 로드해 캐시가 채워진 상태를 만든다.
    await container.read(conversationsProvider.future);
    expect(container.read(conversationsProvider).hasValue, isTrue);

    // 로그아웃 — 동기적으로 세션 정리.
    await container.read(authProvider.notifier).logout();

    // (a) 토큰이 ApiClient와 보안 저장소에서 모두 제거됨.
    expect(api.accessToken, isNull);
    expect(api.refreshToken, isNull);
    final stored = await tokens.read();
    expect(stored.access, isNull);
    expect(stored.refresh, isNull);

    // (b) AuthState가 비로그인으로 리셋(이전 사용자 정보 제거).
    final auth = container.read(authProvider);
    expect(auth.loggedIn, isFalse);
    expect(auth.userId, isNull);
    expect(auth.loading, isFalse);

    // (c) 대화목록 프로바이더가 무효화되어 더 이상 이전 데이터를 들고 있지 않음.
    expect(container.read(conversationsProvider).isLoading, isTrue);
  });
}
