import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// 사용자가 Apple 로그인을 취소했을 때 던지는 신호(에러 아님).
/// 호출 측은 이걸 잡아 조용히 무시한다(안내 문구 없이).
class AppleSignInCancelled implements Exception {
  const AppleSignInCancelled();
}

/// Apple identity token을 받아오는 얇은 추상화(google_sign_in_service.dart와 동일 패턴).
///
/// 설계 의도:
///  - 로그인 화면이 sign_in_with_apple 플러그인 API에 직접 묶이지 않게 격리한다.
///  - 위젯 테스트에서 가짜 구현을 주입해 토큰/취소/에러 흐름을 검증 가능.
abstract class AppleSignInService {
  /// Apple 로그인 UI를 띄우고 identity token(JWT)을 반환한다.
  /// 사용자가 취소하면 [AppleSignInCancelled]를 던진다.
  /// 토큰을 못 받으면 [Exception]을 던진다.
  Future<String> obtainIdentityToken();
}

/// sign_in_with_apple 플러그인 기반 실제 구현.
class PluginAppleSignInService implements AppleSignInService {
  @override
  Future<String> obtainIdentityToken() async {
    // nonce는 이 로그인 요청에 토큰을 묶어 재전송(replay) 공격을 막는다.
    // raw nonce를 만들고, 그 SHA-256 해시를 Apple에 전달하면
    // Apple이 발급하는 identityToken(JWT) 안에 해시값이 박혀 돌아온다.
    // (Apple 권장: 요청에는 해시를 보내고, 서버 검증 시 raw nonce와 대조)
    final rawNonce = _generateRawNonce();
    final hashedNonce = _sha256Hex(rawNonce);

    // NOTE: raw nonce를 서버로 왕복시켜 JWT의 nonce 클레임과 대조하는 단계는
    // 아직 미배선이다(서버 측 nonce 수신 필드는 off-limits인 auth.py에 위치).
    // 따라서 현재는 Apple 측에서의 방어(defense-in-depth)로만 작동한다.

    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        // 해시된 nonce를 전달 → 반환 토큰이 이 요청에 바인딩된다.
        nonce: hashedNonce,
        // TODO(web): 웹/Android 로그인은 webAuthenticationOptions(clientId, redirectUri)를
        // 외부 설정(Apple Service ID + redirect URI)으로 구성해야 동작한다. 현재 미구성.
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        throw const AppleSignInCancelled();
      }
      rethrow;
    }
    final token = credential.identityToken;
    if (token == null || token.isEmpty) {
      throw Exception('Apple identity 토큰을 받지 못했습니다.');
    }
    return token;
  }

  /// 암호학적으로 안전한 난수 32바이트를 base64Url로 인코딩한 raw nonce 생성.
  String _generateRawNonce() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// raw nonce의 SHA-256 해시를 16진수 문자열로 반환(Apple에 전달할 값).
  String _sha256Hex(String input) {
    final digest = sha256.convert(utf8.encode(input));
    return digest.toString();
  }
}
