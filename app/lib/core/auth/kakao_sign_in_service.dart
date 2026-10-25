import 'package:flutter/foundation.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart';

/// 사용자가 카카오 로그인을 취소했을 때 던지는 신호(에러 아님).
/// 호출 측은 이걸 잡아 조용히 무시한다(안내 문구 없이).
class KakaoSignInCancelled implements Exception {
  const KakaoSignInCancelled();
}

/// 카카오 access token을 받아오는 얇은 추상화(google/apple 서비스와 동일 패턴).
///
/// 설계 의도:
///  - 로그인 화면이 kakao_flutter_sdk_user 플러그인 API에 직접 묶이지 않게 격리한다.
///  - 위젯 테스트에서 가짜 구현을 주입해 토큰/취소/에러 흐름을 검증 가능.
abstract class KakaoSignInService {
  /// 카카오 로그인 UI를 띄우고 OAuth access token을 반환한다.
  /// 사용자가 취소하면 [KakaoSignInCancelled]를 던진다.
  /// 토큰을 못 받으면 [Exception]을 던진다.
  Future<String> obtainAccessToken();
}

/// kakao_flutter_sdk_user 플러그인 기반 실제 구현.
///
/// 모바일은 카카오톡 앱이 설치돼 있으면 앱 로그인(talk)을, 아니면 카카오계정
/// 웹 로그인을 시도한다. 웹은 항상 카카오계정 로그인.
class PluginKakaoSignInService implements KakaoSignInService {
  @override
  Future<String> obtainAccessToken() async {
    try {
      OAuthToken token;
      if (!kIsWeb && await isKakaoTalkInstalled()) {
        try {
          token = await UserApi.instance.loginWithKakaoTalk();
        } catch (_) {
          // 카카오톡 로그인 실패(사용자가 앱에서 취소 등) → 계정 웹 로그인 폴백.
          token = await UserApi.instance.loginWithKakaoAccount();
        }
      } else {
        token = await UserApi.instance.loginWithKakaoAccount();
      }
      return token.accessToken;
    } on KakaoAuthException catch (e) {
      // 사용자가 동의 화면에서 취소.
      if (e.error == AuthErrorCause.accessDenied) {
        throw const KakaoSignInCancelled();
      }
      rethrow;
    } on KakaoClientException catch (e) {
      if (e.reason == ClientErrorCause.cancelled) {
        throw const KakaoSignInCancelled();
      }
      rethrow;
    }
  }
}
