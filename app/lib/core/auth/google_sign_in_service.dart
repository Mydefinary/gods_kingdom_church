import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../config.dart';
import 'google_web_button.dart';

/// 사용자가 구글 로그인을 취소했을 때 던지는 신호(에러 아님).
/// 호출 측은 이걸 잡아 조용히 무시한다(안내 문구 없이).
class GoogleSignInCancelled implements Exception {
  const GoogleSignInCancelled();
}

/// 구글 ID 토큰을 받아오는 얇은 추상화(BL-07).
///
/// 설계 의도:
///  - 로그인 화면이 google_sign_in 플러그인 API에 직접 묶이지 않게 한다
///    (플러그인 메이저 버전마다 API가 크게 바뀌므로 한 곳에 격리).
///  - 위젯 테스트에서 가짜 구현을 주입해 토큰/취소/에러 흐름을 검증 가능.
///
/// 플랫폼별 로그인 트리거 방식이 다르다:
///  - 모바일(iOS/Android): 커스텀 버튼 → [obtainIdToken]() (authenticate 플로우).
///  - 웹: google_sign_in 7.x가 authenticate()를 지원하지 않으므로, GIS가
///    렌더한 공식 버튼([buildWebButton])을 눌러야 하고, 그 결과 idToken은
///    [idTokenStream]으로 비동기 도착한다.
abstract class GoogleSignInService {
  /// 웹에서 커스텀 버튼 대신 GIS 렌더 버튼을 써야 하면 false.
  /// (모바일은 true — 기존 커스텀 버튼 + [obtainIdToken] 유지)
  bool get usesNativeButton;

  /// 웹 GIS 플로우를 준비한다(스트림 구독 등). 모바일은 no-op이어도 무방.
  /// 여러 번 호출돼도 안전(idempotent)해야 한다.
  Future<void> ensureReady();

  /// 모바일 전용: 로그인 UI를 띄우고 ID 토큰을 반환한다.
  /// 사용자가 취소하면 [GoogleSignInCancelled]를 던진다.
  /// 토큰을 못 받으면 [GoogleSignInException]을 던진다.
  /// (웹에서는 [buildWebButton] + [idTokenStream]을 쓰며 호출하지 않는다)
  Future<String> obtainIdToken();

  /// 웹 전용: GIS 공식 로그인 버튼 위젯. 사용자가 누르면 [idTokenStream]으로
  /// idToken이 흘러온다. 모바일에서는 빈 위젯.
  Widget buildWebButton();

  /// 웹 전용: GIS 버튼 로그인 성공 시 idToken을 방출하는 스트림.
  /// 모바일에서는 빈 스트림.
  Stream<String> get idTokenStream;
}

/// google_sign_in 플러그인 기반 실제 구현.
class PluginGoogleSignInService implements GoogleSignInService {
  bool _initialized = false;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _eventSub;
  final StreamController<String> _idTokens = StreamController<String>.broadcast();

  @override
  bool get usesNativeButton => !kIsWeb;

  @override
  Stream<String> get idTokenStream => _idTokens.stream;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize(
      // 서버가 검증하는 audience = 웹 클라이언트 ID.
      serverClientId: AppConfig.googleWebClientId,
      clientId: kIsWeb
          ? AppConfig.googleWebClientId
          : (AppConfig.googleIosClientId.isNotEmpty
              ? AppConfig.googleIosClientId
              : null),
    );
    _initialized = true;
  }

  @override
  Future<void> ensureReady() async {
    await _ensureInitialized();
    // 웹: GIS 버튼 클릭 결과가 authenticationEvents로 들어오므로 구독해 둔다.
    if (kIsWeb && _eventSub == null) {
      _eventSub = GoogleSignIn.instance.authenticationEvents.listen(
        (event) {
          if (event is GoogleSignInAuthenticationEventSignIn) {
            final idToken = event.user.authentication.idToken;
            if (idToken != null && idToken.isNotEmpty) {
              _idTokens.add(idToken);
            }
          }
        },
        onError: (_) {
          // GIS 실패는 화면이 별도 안내; 여기서는 스트림을 죽이지 않는다.
        },
      );
    }
  }

  @override
  Future<String> obtainIdToken() async {
    // 웹에서는 authenticate()가 미지원이므로 GIS 버튼 + idTokenStream을 써야 한다.
    if (kIsWeb) {
      throw const GoogleSignInException(
        code: GoogleSignInExceptionCode.unknownError,
        description: '웹에서는 GIS 버튼으로 로그인합니다.',
      );
    }
    await _ensureInitialized();
    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate(
        scopeHint: const ['email'],
      );
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const GoogleSignInCancelled();
      }
      rethrow;
    }
    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const GoogleSignInException(
        code: GoogleSignInExceptionCode.unknownError,
        description: 'ID 토큰을 받지 못했습니다.',
      );
    }
    return idToken;
  }

  @override
  Widget buildWebButton() => buildGoogleWebButton();
}
