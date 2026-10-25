import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/apple_sign_in_service.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/google_sign_in_service.dart';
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

class _FakeGoogleService implements GoogleSignInService {
  _FakeGoogleService({this.token = 'fake-id-token'});
  final String token;
  final StreamController<String> _tokens = StreamController<String>.broadcast();

  @override
  bool get usesNativeButton => true;
  @override
  Stream<String> get idTokenStream => _tokens.stream;
  @override
  Future<void> ensureReady() async {}
  @override
  Widget buildWebButton() => const SizedBox.shrink();
  @override
  Future<String> obtainIdToken() async => token;
}

class _FakeAppleService implements AppleSignInService {
  _FakeAppleService({this.token = 'fake-apple-token'});
  final String token;
  @override
  Future<String> obtainIdentityToken() async => token;
}

class _FakeKakaoService implements KakaoSignInService {
  _FakeKakaoService({this.token = 'fake-kakao-token'});
  final String token;
  @override
  Future<String> obtainAccessToken() async => token;
}

/// 초대제 서버를 흉내 내는 ApiClient.
/// - invite_code 없이 오면 403 invite_required.
/// - invite_code == [validCode]면 가입 성공(토큰 반환).
/// - 그 외 코드는 다시 403 invite_required(코드 오류).
/// 각 요청의 (token, invite_code)를 기록해 "같은 토큰 재사용"을 검증한다.
class _InviteGateApi extends FakeApiClient {
  _InviteGateApi({this.validCode = 'GOLDEN'});
  final String validCode;
  final List<Map<String, dynamic>> calls = [];

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    calls.add(body);
    final invite = body['invite_code'];
    if (invite == null) {
      throw ApiException(
        403,
        jsonEncode({
          'detail': {'code': 'invite_required', 'message': '초대코드가 필요합니다'}
        }),
      );
    }
    if (invite != validCode) {
      throw ApiException(
        403,
        jsonEncode({
          'detail': {'code': 'invite_required', 'message': '초대코드가 필요합니다'}
        }),
      );
    }
    return {
      'access_token': 'a',
      'refresh_token': 'r',
      'user': {'id': 'u1', 'nickname': '신규유저', 'email_verified': true},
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
    AppleSignInService? apple,
    KakaoSignInService? kakao,
  }) {
    return ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        googleSignInConfiguredProvider.overrideWithValue(true),
        appleSignInConfiguredProvider.overrideWithValue(true),
        kakaoSignInConfiguredProvider.overrideWithValue(true),
        wsClientProvider.overrideWithValue(_FakeWsClient()),
        tokenStoreProvider.overrideWithValue(
          SecureTokenStore(backend: InMemoryTokenBackend()),
        ),
        if (google != null)
          googleSignInServiceProvider.overrideWithValue(google),
        if (apple != null) appleSignInServiceProvider.overrideWithValue(apple),
        if (kakao != null) kakaoSignInServiceProvider.overrideWithValue(kakao),
      ],
      child: const L10nApp(home: LoginScreen()),
    );
  }

  testWidgets(
      '구글 신규가입: invite_required → 다이얼로그 노출 → 코드 입력 → 같은 토큰 재전송 → 성공',
      (tester) async {
    final api = _InviteGateApi(validCode: 'GOLDEN');
    await tester.pumpWidget(wrap(
      api: api,
      google: _FakeGoogleService(token: 'tok-1'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Google로 로그인'));
    await tester.tap(find.text('Google로 로그인'));
    // _busy 스피너가 무한 애니메이션이라 pumpAndSettle 대신 유한 pump로 진행.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 1차: 초대코드 없이 보냈고 invite_required → 다이얼로그가 떠야 한다.
    expect(find.text('초대코드 입력'), findsOneWidget);
    expect(find.text('가입에는 초대코드가 필요해요.'), findsOneWidget);

    // 코드 입력 후 확인.
    await tester.enterText(find.byType(TextField).last, 'GOLDEN');
    await tester.tap(find.text('확인'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 다이얼로그가 닫히고 에러 표시 없음(성공).
    expect(find.text('초대코드 입력'), findsNothing);
    expect(find.textContaining('실패'), findsNothing);

    // 같은 토큰(tok-1)이 두 요청 모두에 쓰였고, 2차엔 invite_code가 포함됨.
    expect(api.calls.length, 2);
    expect(api.calls[0], {'id_token': 'tok-1'});
    expect(api.calls[1], {'id_token': 'tok-1', 'invite_code': 'GOLDEN'});
  });

  testWidgets('틀린 코드 → 다시 invite_required → 오류 안내 + 재입력 → 성공',
      (tester) async {
    final api = _InviteGateApi(validCode: 'GOLDEN');
    await tester.pumpWidget(wrap(
      api: api,
      apple: _FakeAppleService(token: 'apl-1'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Apple로 로그인'));
    await tester.tap(find.text('Apple로 로그인'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('초대코드 입력'), findsOneWidget);

    // 1차 입력: 틀린 코드.
    await tester.enterText(find.byType(TextField).last, 'WRONG');
    await tester.tap(find.text('확인'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 다이얼로그 재노출 + 오류 안내.
    expect(find.text('초대코드 입력'), findsOneWidget);
    expect(find.text('초대코드가 올바르지 않아요'), findsOneWidget);

    // 2차 입력: 올바른 코드 → 성공.
    await tester.enterText(find.byType(TextField).last, 'GOLDEN');
    await tester.tap(find.text('확인'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('초대코드 입력'), findsNothing);
    expect(find.textContaining('실패'), findsNothing);

    // 3번 호출: (없음) → WRONG → GOLDEN, 모두 같은 토큰.
    expect(api.calls.length, 3);
    expect(api.calls[0], {'identity_token': 'apl-1'});
    expect(api.calls[1], {'identity_token': 'apl-1', 'invite_code': 'WRONG'});
    expect(api.calls[2], {'identity_token': 'apl-1', 'invite_code': 'GOLDEN'});
  });

  testWidgets('초대코드 다이얼로그에서 취소 → 조용히 종료(에러 없음, 미가입)',
      (tester) async {
    final api = _InviteGateApi(validCode: 'GOLDEN');
    await tester.pumpWidget(wrap(
      api: api,
      kakao: _FakeKakaoService(token: 'kko-1'),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('카카오 로그인'));
    await tester.tap(find.text('카카오 로그인'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('초대코드 입력'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 다이얼로그 닫힘 + 에러 표시 없음 + 가입 재시도 없음(1회만 호출).
    expect(find.text('초대코드 입력'), findsNothing);
    expect(find.textContaining('실패'), findsNothing);
    expect(api.calls.length, 1);
  });
}
