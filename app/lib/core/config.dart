/// 서버 주소: 빌드 시 --dart-define=API_BASE=... 로 교체 가능.
/// 기본값은 이 프로젝트의 로컬 API 포트 8900(PRD 10.2, 세바스찬 8800과 충돌 금지).
/// WebSocket 주소([wsBase])는 같은 호스트에서 http→ws로 바꿔 만든다(경로는 세바스찬과 동일).
class AppConfig {
  static const apiBase = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://127.0.0.1:8900',
  );

  /// Cloudflare Turnstile 공개 site key. 공개값이라 default 가능.
  /// 빈 문자열이면 가입/재설정 화면에서 위젯을 렌더하지 않음(graceful).
  /// Turnstile 위젯이 도메인 검증에 쓰는 기준 URL(사이트 키에 등록한 호스트와 같아야 함).
  /// TODO_REPLACE: 교회 도메인 확정 후 --dart-define=TURNSTILE_BASE_URL=https://app.<도메인>/
  static const turnstileBaseUrl = String.fromEnvironment(
    'TURNSTILE_BASE_URL',
    defaultValue: 'http://localhost/',
  );

  static const turnstileSiteKey = String.fromEnvironment(
    'TURNSTILE_SITE_KEY',
    defaultValue: '', // TODO_REPLACE: 교회용 Turnstile site key(--dart-define)
  );

  /// Google 로그인용 OAuth 클라이언트 ID (BL-07).
  /// google_sign_in이 ID 토큰을 받을 때 audience로 쓰는 **웹 클라이언트 ID**.
  /// 운영자가 빌드 시 --dart-define=GOOGLE_WEB_CLIENT_ID=... 로 주입한다.
  /// 시크릿이 아닌 공개 식별자지만 환경마다 달라 하드코딩하지 않는다.
  /// 빈 문자열이면 로그인 화면에서 구글 버튼을 비활성/안내(graceful).
  static const googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '',
  );

  /// (선택) iOS 전용 클라이언트 ID. 미설정이면 네이티브 plist 값을 사용.
  static const googleIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );

  static bool get googleSignInConfigured => googleWebClientId.isNotEmpty;

  /// Apple 로그인은 별도 클라이언트 키 주입이 필요 없다(네이티브 capability/웹은
  /// Service ID 기반). 서버 OAuth 엔드포인트가 켜져 있으면 동작하므로 기본 활성.
  /// 운영자가 임시로 끄고 싶을 때를 위해 dart-define으로 비활성 가능.
  /// --dart-define=APPLE_SIGN_IN_DISABLED=true 면 버튼 비활성/안내.
  static const appleSignInDisabled = bool.fromEnvironment(
    'APPLE_SIGN_IN_DISABLED',
    defaultValue: false,
  );

  static bool get appleSignInConfigured => !appleSignInDisabled;

  /// Kakao 네이티브 앱키(모바일) — kakao_flutter_sdk 초기화에 필요.
  /// 운영자가 빌드 시 --dart-define=KAKAO_NATIVE_APP_KEY=... 로 주입.
  /// 시크릿은 아니지만 환경마다 달라 하드코딩하지 않는다. 빈 문자열이면
  /// (웹 JS 키도 없으면) 카카오 버튼을 비활성/안내(graceful).
  static const kakaoNativeAppKey = String.fromEnvironment(
    'KAKAO_NATIVE_APP_KEY',
    defaultValue: '',
  );

  /// Kakao 웹(JavaScript) 키 — 웹 빌드에서 KakaoSdk.init에 사용.
  /// --dart-define=KAKAO_JS_KEY=... 로 주입.
  static const kakaoJsKey = String.fromEnvironment(
    'KAKAO_JS_KEY',
    defaultValue: '',
  );

  /// 카카오 로그인 설정 여부 — 네이티브 또는 웹 키 중 하나라도 있으면 설정됨.
  static bool get kakaoSignInConfigured =>
      kakaoNativeAppKey.isNotEmpty || kakaoJsKey.isNotEmpty;

  static String get wsBase =>
      apiBase.replaceFirst('https', 'wss').replaceFirst('http', 'ws');
}
