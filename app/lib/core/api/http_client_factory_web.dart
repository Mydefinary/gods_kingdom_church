import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

/// 웹 — refresh 쿠키(HttpOnly)를 크로스오리진(API 도메인 ↔ app.<도메인>) 요청에
/// 실어보내려면 withCredentials=true가 필수(BL-47).
http.Client createHttpClient() => BrowserClient()..withCredentials = true;
