import 'package:http/http.dart' as http;

/// 비웹(모바일·데스크톱) — 기본 클라이언트. 쿠키를 쓰지 않고 Bearer 헤더로 인증한다.
http.Client createHttpClient() => http.Client();
