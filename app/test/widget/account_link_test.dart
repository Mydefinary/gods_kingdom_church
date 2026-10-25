// ──────────────────────────────────────────────
// account_link_test.dart
//
// 프로필 화면 "계정 연동" 섹션 위젯 테스트.
//
// 검증:
//  - 구글/Apple/카카오 연동 버튼이 노출된다.
//  - 미설정 provider 버튼은 비활성(onTap 없음).
//  - 연동 탭 → 토큰 획득 → POST /auth/oauth/{provider}/link 호출 → 성공 안내.
//  - 409(이미 다른 계정) → 안내. 503(준비 중) → 안내.
//  - 서버 oauth_providers에 있으면 "연동됨" 표시.
// ──────────────────────────────────────────────
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/apple_sign_in_service.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/google_sign_in_service.dart';
import 'package:church_app/core/auth/kakao_sign_in_service.dart';
import 'package:church_app/features/profile/settings_screen.dart';

import '../helpers/fake_api_client.dart';
import '../helpers/l10n_app.dart';

/// 미리 정한 idToken을 반환하거나(취소/에러를) 던지는 가짜 Google 서비스.
class _FakeGoogleService implements GoogleSignInService {
  _FakeGoogleService({this.token = 'g-tok', this.throwError});
  final String token;
  final Object? throwError;

  @override
  bool get usesNativeButton => true;
  @override
  Future<void> ensureReady() async {}
  @override
  Stream<String> get idTokenStream => const Stream<String>.empty();
  @override
  Widget buildWebButton() => const SizedBox.shrink();

  @override
  Future<String> obtainIdToken() async {
    if (throwError != null) throw throwError!;
    return token;
  }
}

class _FakeAppleService implements AppleSignInService {
  @override
  Future<String> obtainIdentityToken() async => 'a-tok';
}

class _FakeKakaoService implements KakaoSignInService {
  _FakeKakaoService({this.token = 'k-tok'});
  final String token;

  @override
  Future<String> obtainAccessToken() async => token;
}

/// /me는 [me]를, link POST는 기록(또는 지정 status로 throw)하는 ApiClient.
class _LinkApi extends FakeApiClient {
  _LinkApi(this._me, {this.failStatus});
  final Map<String, dynamic> _me;
  final int? failStatus;

  String? linkPath;
  Map<String, dynamic>? linkBody;

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    if (path == '/me') return _me;
    return const {};
  }

  @override
  Future<Uint8List?> getBytes(String path) async => null;

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    if (path.contains('/link')) {
      linkPath = path;
      linkBody = body;
      if (failStatus != null) throw ApiException(failStatus!, 'link error');
      return const {};
    }
    return const {};
  }
}

Widget _build(
  _LinkApi api, {
  GoogleSignInService? google,
  AppleSignInService? apple,
  KakaoSignInService? kakao,
  bool googleConfigured = true,
  bool appleConfigured = true,
  bool kakaoConfigured = true,
}) {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(api),
      googleSignInConfiguredProvider.overrideWithValue(googleConfigured),
      appleSignInConfiguredProvider.overrideWithValue(appleConfigured),
      kakaoSignInConfiguredProvider.overrideWithValue(kakaoConfigured),
      if (google != null)
        googleSignInServiceProvider.overrideWithValue(google),
      if (apple != null) appleSignInServiceProvider.overrideWithValue(apple),
      if (kakao != null) kakaoSignInServiceProvider.overrideWithValue(kakao),
    ],
    child: const L10nApp(home: SettingsScreen()),
  );
}

Map<String, dynamic> _me({List<String>? linked}) => {
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'avatar_url': null,
      'avatar_original_url': null,
      'oauth_providers': ?linked,
    };

void main() {
  // 프로필은 긴 ListView라 기본 800x600에선 연동 섹션이 화면 밖이다.
  /// 키 큰 뷰포트로 펌프해 연동 섹션까지 한 화면에 렌더되게 한다.
  Future<void> pumpTall(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(w);
    await tester.pumpAndSettle();
  }

  testWidgets('계정 연동 섹션에 구글/Apple/카카오 연동 버튼이 노출된다', (tester) async {
    await pumpTall(tester, _build(_LinkApi(_me())));

    expect(find.text('계정 연동'), findsOneWidget);
    expect(find.text('구글 연동'), findsOneWidget);
    expect(find.text('Apple 연동'), findsOneWidget);
    expect(find.text('카카오 연동'), findsOneWidget);
  });

  testWidgets('미설정 provider 버튼은 비활성(준비 중 안내)', (tester) async {
    await pumpTall(tester, _build(_LinkApi(_me()), kakaoConfigured: false));

    final tile = tester.widget<ListTile>(
      find.ancestor(of: find.text('카카오 연동'), matching: find.byType(ListTile)),
    );
    expect(tile.enabled, isFalse);
    expect(tile.onTap, isNull);
    expect(find.text('아직 준비 중이에요'), findsOneWidget);
  });

  testWidgets('구글 연동 탭 → /auth/oauth/google/link 에 id_token 전송 + 성공 안내',
      (tester) async {
    final api = _LinkApi(_me());
    await pumpTall(tester, _build(
      api,
      google: _FakeGoogleService(token: 'gg-1'),
    ));

    await tester.tap(find.text('구글 연동'));
    await tester.pumpAndSettle();

    expect(api.linkPath, '/auth/oauth/google/link');
    expect(api.linkBody, {'id_token': 'gg-1'});
    expect(find.text('구글 계정이 연동되었어요.'), findsOneWidget);
  });

  testWidgets('카카오 연동 탭 → access_token 전송', (tester) async {
    final api = _LinkApi(_me());
    await pumpTall(tester, _build(
      api,
      kakao: _FakeKakaoService(token: 'kk-1'),
    ));

    await tester.tap(find.text('카카오 연동'));
    await tester.pumpAndSettle();

    expect(api.linkPath, '/auth/oauth/kakao/link');
    expect(api.linkBody, {'access_token': 'kk-1'});
  });

  testWidgets('409면 이미 다른 계정 연결 안내', (tester) async {
    final api = _LinkApi(_me(), failStatus: 409);
    await pumpTall(tester, _build(
      api,
      google: _FakeGoogleService(),
    ));

    await tester.tap(find.text('구글 연동'));
    await tester.pumpAndSettle();

    expect(find.text('이미 다른 계정에 연결된 소셜 계정이에요.'), findsOneWidget);
  });

  testWidgets('503이면 준비 중 안내', (tester) async {
    final api = _LinkApi(_me(), failStatus: 503);
    await pumpTall(tester, _build(
      api,
      apple: _FakeAppleService(),
    ));

    await tester.tap(find.text('Apple 연동'));
    await tester.pumpAndSettle();

    expect(find.text('Apple 연동은 아직 준비 중이에요.'), findsOneWidget);
  });

  testWidgets('이미 연동된 provider는 "연동됨"으로 표시되고 비활성', (tester) async {
    await pumpTall(tester, _build(_LinkApi(_me(linked: ['google']))));

    final tile = tester.widget<ListTile>(
      find.ancestor(of: find.text('구글 연동'), matching: find.byType(ListTile)),
    );
    expect(tile.enabled, isFalse);
    expect(find.text('연동됨'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('취소(Cancelled) 시 에러 안내 없이 조용히 종료', (tester) async {
    final api = _LinkApi(_me());
    await pumpTall(tester, _build(
      api,
      google: _FakeGoogleService(throwError: const GoogleSignInCancelled()),
    ));

    await tester.tap(find.text('구글 연동'));
    await tester.pumpAndSettle();

    expect(api.linkPath, isNull); // 서버 호출 안 함
    expect(find.textContaining('실패'), findsNothing);
    expect(find.textContaining('연동되었어요'), findsNothing);
  });
}
