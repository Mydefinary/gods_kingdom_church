import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/google_sign_in_service.dart';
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

/// 미리 정한 토큰을 반환하거나(취소/에러를) 던지는 가짜 구글 서비스.
/// 기본은 모바일 분기(커스텀 버튼 + obtainIdToken). [nativeButton]=false면
/// 웹 분기(GIS 렌더 버튼 + idTokenStream)를 흉내 낸다.
class _FakeGoogleService implements GoogleSignInService {
  _FakeGoogleService({
    this.token = 'fake-id-token',
    this.throwError,
    this.nativeButton = true,
  });
  final String token;
  final Object? throwError;
  final bool nativeButton;
  final StreamController<String> _tokens = StreamController<String>.broadcast();

  @override
  bool get usesNativeButton => nativeButton;

  @override
  Stream<String> get idTokenStream => _tokens.stream;

  @override
  Future<void> ensureReady() async {}

  /// 테스트에서 GIS 버튼 클릭을 흉내 내어 idToken을 흘려보낸다.
  void emitToken(String t) => _tokens.add(t);

  @override
  Widget buildWebButton() =>
      const Text('GIS 버튼', key: ValueKey('gis-web-button'));

  @override
  Future<String> obtainIdToken() async {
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

/// loginWithGoogle 호출 시 어떤 경로/본문이 갔는지 기록하는 ApiClient.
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
    GoogleSignInService? google,
    bool configured = true,
  }) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        googleSignInConfiguredProvider.overrideWithValue(configured),
        // 이 스위트는 Google 분기만 검증한다. Apple/Kakao "준비 중" 안내가
        // '준비 중' findsNothing 단언에 섞이지 않도록 설정됨으로 고정.
        appleSignInConfiguredProvider.overrideWithValue(true),
        kakaoSignInConfiguredProvider.overrideWithValue(true),
        wsClientProvider.overrideWithValue(_FakeWsClient()),
        tokenStoreProvider.overrideWithValue(
          SecureTokenStore(backend: InMemoryTokenBackend()),
        ),
        if (google != null)
          googleSignInServiceProvider.overrideWithValue(google),
      ],
      child: const L10nApp(home: LoginScreen()),
    );
  }

  testWidgets('Google 버튼이 로그인 화면에 노출된다', (tester) async {
    await tester.pumpWidget(wrap(api: FakeApiClient()));
    await tester.pumpAndSettle();
    expect(find.text('Google로 로그인'), findsOneWidget);
  });

  testWidgets('클라이언트 ID 미설정이면 버튼 비활성 + 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(api: FakeApiClient(), configured: false));
    await tester.pumpAndSettle();

    expect(find.text('구글 로그인은 아직 준비 중이에요'), findsOneWidget);
    final btn = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Google로 로그인'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(btn.onPressed, isNull); // 비활성
  });

  testWidgets('Google 버튼 탭 → /auth/oauth/google 에 id_token 전송', (tester) async {
    final api = _RecordingApi();
    await tester.pumpWidget(wrap(
      api: api,
      google: _FakeGoogleService(token: 'tok-123'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Google로 로그인'));
    await tester.tap(find.text('Google로 로그인'));
    await tester.pumpAndSettle();

    expect(api.path, '/auth/oauth/google');
    expect(api.body, {'id_token': 'tok-123'});
  });

  testWidgets('서버 503이면 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(
      api: _ServiceUnavailableApi(),
      google: _FakeGoogleService(),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Google로 로그인'));
    await tester.tap(find.text('Google로 로그인'));
    await tester.pumpAndSettle();

    expect(find.text('구글 로그인은 아직 준비 중이에요'), findsOneWidget);
  });

  testWidgets('사용자가 취소하면 에러 표시 없이 조용히 종료', (tester) async {
    await tester.pumpWidget(wrap(
      api: _RecordingApi(),
      google: _FakeGoogleService(throwError: const GoogleSignInCancelled()),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Google로 로그인'));
    await tester.tap(find.text('Google로 로그인'));
    await tester.pumpAndSettle();

    expect(find.textContaining('실패'), findsNothing);
    expect(find.textContaining('준비 중'), findsNothing);
  });

  // --- 웹 분기(GIS 렌더 버튼) ---
  // usesNativeButton=false인 서비스를 주입하면 웹 분기를 흉내 낼 수 있다:
  // 커스텀 'Google로 로그인' 버튼 대신 GIS 렌더 버튼이 노출되고,
  // idTokenStream으로 도착한 토큰이 서버 OAuth 로그인으로 연결된다.

  testWidgets('웹 분기: 커스텀 버튼 대신 GIS 렌더 버튼을 노출한다', (tester) async {
    await tester.pumpWidget(wrap(
      api: FakeApiClient(),
      google: _FakeGoogleService(nativeButton: false),
    ));
    await tester.pumpAndSettle();

    // 모바일 커스텀 버튼은 없고, GIS 렌더 버튼이 떠 있어야 한다.
    expect(find.text('Google로 로그인'), findsNothing);
    expect(find.byKey(const ValueKey('gis-web-button')), findsOneWidget);
  });

  testWidgets('웹 분기: GIS 토큰 도착 → /auth/oauth/google 에 id_token 전송',
      (tester) async {
    final api = _RecordingApi();
    final google = _FakeGoogleService(nativeButton: false);
    await tester.pumpWidget(wrap(api: api, google: google));
    await tester.pumpAndSettle();

    // GIS 버튼 클릭으로 idToken이 스트림에 도착한 상황을 흉내 낸다.
    google.emitToken('web-tok-999');
    await tester.pumpAndSettle();

    expect(api.path, '/auth/oauth/google');
    expect(api.body, {'id_token': 'web-tok-999'});
  });

  testWidgets('웹 분기: 미설정이면 GIS 버튼 없이 준비 중 안내', (tester) async {
    await tester.pumpWidget(wrap(
      api: FakeApiClient(),
      google: _FakeGoogleService(nativeButton: false),
      configured: false,
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('gis-web-button')), findsNothing);
    expect(find.text('구글 로그인은 아직 준비 중이에요'), findsOneWidget);
  });
}
