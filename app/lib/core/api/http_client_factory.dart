import 'package:http/http.dart' as http;

import 'http_client_factory_io.dart'
    if (dart.library.html) 'http_client_factory_web.dart' as impl;

/// 플랫폼별 http.Client 생성 (BL-47).
///
/// 웹은 refresh 토큰을 HttpOnly 쿠키(서버)로 주고받으므로, 크로스오리진 XHR가 쿠키를
/// 실어보내도록 `withCredentials=true`인 BrowserClient를 반환한다. 그 외 플랫폼(모바일·
/// 데스크톱)은 기본 클라이언트를 그대로 쓴다(쿠키 미사용, Bearer 헤더 인증).
http.Client createHttpClient() => impl.createHttpClient();
