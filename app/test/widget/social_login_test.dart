import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/apple_sign_in_service.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/kakao_sign_in_service.dart';
import 'package:church_app/core/auth/secure_token_store.dart';
import 'package:church_app/core/ws/ws_client.dart';
import 'package:church_app/features/auth/login_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_api_client.dart';
import '../helpers/l10n_app.dart';

/// 실제 소켓을 열지 않는 WsClient — 로그인 성공 흐름의 connect()를 no-op으로.
class _FakeWsClient extends WsClient {
  _FakeWsClient() : super(tokenProvider: () async => null);
  @override
  Future<void> connect() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> reconnect() async {}
}

/// 미리 정한 토큰을 반환하거나(취소/에러를) 던지는 가짜 Apple 서비스.
class _FakeAppleService implements AppleSignInService {
  _FakeAppleService({this.token = 'fake-apple-token', this.throwError});
  final String token;
  final Object? throwError;

  @override
  Future<String> obtainIdentityToken() async {
    if (throwError != null) throw throwError!;
    return token;
  }
}

/// 미리 정한 토큰을 반환하거나(취소/에러를) 던지는 가짜 Kakao 서비스.
class _FakeKakaoService implements KakaoSignInService {
  _FakeKakaoService({this.token = 'fake-kakao-token', this.throwError});
  final String token;
  final Object? throwError;

  @override
  Future<String> obtainAccessToken() async {
    if (throwError != null) throw throwError!;
    return token;
  }
}

/// 503(미설정)을 던지는 ApiClient — 서버 준비중 분기 검증용.
class _ServiceUnavailableApi extends FakeApiClient {
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    throw ApiException(503, 'oauth disabled');
  }
}

/// 어떤 경로/본문이 갔는지 기록하는 ApiClient.
class _RecordingApi extends FakeApiClient {
  String? path;
  Map<String, dynamic>? body;
  @override
  Future<Map<String, dynamic>> post(String p, Map<String, dynamic> b) async {
    path = p;
    body = b;
    return {
      'access_token': 'a',
      'refresh_token': 'r',
      'user': {'id': 'u1', 'nickname': '홍길동', 'email_verified': true},
    };
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget wrap({
    required ApiClient api,
    AppleSignInService? apple,
    KakaoSignInService? kakao,
    bool appleConfigured = true,
    bool kakaoConfigured = true,
  }) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        // 다른 소셜 버튼 설정 분기는 이 스위트와 무관하게 고정.
        googleSignInConfiguredProvider.overrideWithValue(true),
        appleSignInConfiguredProvider.overrideWithValue(appleConfigured),
        kakaoSignInConfiguredProvider.overrideWithValue(kakaoConfigured),
        wsClientProvider.overrideWithValue(_FakeWsClient()),
        tokenStoreProvider.overrideWithValue(
          SecureTokenStore(backend: InMemoryTokenBackend()),
        ),
        if (apple != null)
          appleSignInServiceProvider.overrideWithValue(apple),
        if (kakao != null)
          kakaoSignInServiceProvider.overrideWithValue(kakao),
      ],
      child: const L10nApp(home: LoginScreen()),
    );
  }

  testWidgets('Apple·카카오 버튼이 로그인 화면에 노출된다', (tester) async {
    await tester.pumpWidget(wrap(api: FakeApiClient()));
    await tester.pumpAndSettle();
    expect(find.text('Apple로 로그인'), findsOneWidget);
    expect(find.text('카카오 로그인'), findsOneWidget);
  });

  testWidgets('Apple 미설정이면 버튼 비활성 + 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(api: FakeApiClient(), appleConfigured: false));
    await tester.pumpAndSettle();

    expect(find.text('Apple 로그인은 아직 준비 중이에요'), findsOneWidget);
    final btn = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Apple로 로그인'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(btn.onPressed, isNull); // 비활성
  });

  testWidgets('카카오 키 미설정이면 버튼 비활성 + 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(api: FakeApiClient(), kakaoConfigured: false));
    await tester.pumpAndSettle();

    expect(find.text('카카오 로그인은 아직 준비 중이에요'), findsOneWidget);
    final btn = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('카카오 로그인'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(btn.onPressed, isNull); // 비활성
  });

  testWidgets('Apple 버튼 탭 → /auth/oauth/apple 에 identity_token 전송', (tester) async {
    final api = _RecordingApi();
    await tester.pumpWidget(wrap(
      api: api,
      apple: _FakeAppleService(token: 'apl-123'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Apple로 로그인'));
    await tester.tap(find.text('Apple로 로그인'));
    await tester.pumpAndSettle();

    expect(api.path, '/auth/oauth/apple');
    expect(api.body, {'identity_token': 'apl-123'});
  });

  testWidgets('카카오 버튼 탭 → /auth/oauth/kakao 에 access_token 전송', (tester) async {
    final api = _RecordingApi();
    await tester.pumpWidget(wrap(
      api: api,
      kakao: _FakeKakaoService(token: 'kko-123'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('카카오 로그인'));
    await tester.tap(find.text('카카오 로그인'));
    await tester.pumpAndSettle();

    expect(api.path, '/auth/oauth/kakao');
    expect(api.body, {'access_token': 'kko-123'});
  });

  testWidgets('Apple 서버 503이면 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(
      api: _ServiceUnavailableApi(),
      apple: _FakeAppleService(),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Apple로 로그인'));
    await tester.tap(find.text('Apple로 로그인'));
    await tester.pumpAndSettle();

    expect(find.text('Apple 로그인은 아직 준비 중이에요'), findsOneWidget);
  });

  testWidgets('카카오 서버 503이면 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(
      api: _ServiceUnavailableApi(),
      kakao: _FakeKakaoService(),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('카카오 로그인'));
    await tester.tap(find.text('카카오 로그인'));
    await tester.pumpAndSettle();

    expect(find.text('카카오 로그인은 아직 준비 중이에요'), findsOneWidget);
  });

  testWidgets('Apple 취소 시 에러 표시 없이 조용히 종료', (tester) async {
    await tester.pumpWidget(wrap(
      api: _RecordingApi(),
      apple: _FakeAppleService(throwError: const AppleSignInCancelled()),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Apple로 로그인'));
    await tester.tap(find.text('Apple로 로그인'));
    await tester.pumpAndSettle();

    expect(find.textContaining('실패'), findsNothing);
    expect(find.textContaining('준비 중'), findsNothing);
  });

  testWidgets('카카오 취소 시 에러 표시 없이 조용히 종료', (tester) async {
    await tester.pumpWidget(wrap(
      api: _RecordingApi(),
      kakao: _FakeKakaoService(throwError: const KakaoSignInCancelled()),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('카카오 로그인'));
    await tester.tap(find.text('카카오 로그인'));
    await tester.pumpAndSettle();

    expect(find.textContaining('실패'), findsNothing);
    expect(find.textContaining('준비 중'), findsNothing);
  });
}
