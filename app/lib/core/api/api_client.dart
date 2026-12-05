import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType, parseHttpDate;

import '../config.dart';
import 'http_client_factory.dart';

class ApiException implements Exception {
  final int status;
  final String message;

  /// 응답 헤더(키는 소문자). 테스트·수동 생성 시에는 비어 있다.
  final Map<String, String> headers;

  ApiException(this.status, this.message, {this.headers = const {}});

  /// `Retry-After` 헤더(초 단위 정수 또는 HTTP 날짜)를 해석한 대기 시간.
  /// 헤더가 없거나 해석할 수 없으면 null. 웹은 서버가 CORS로 노출해야 읽힌다.
  Duration? get retryAfter => parseRetryAfter(header('retry-after'));

  /// 대소문자 무시 헤더 조회.
  String? header(String name) {
    final key = name.toLowerCase();
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == key) return e.value;
    }
    return null;
  }

  /// `Retry-After` 값 해석. 음수·형식 오류는 null, 이미 지난 날짜는 0초.
  static Duration? parseRetryAfter(String? raw, {DateTime? now}) {
    final v = raw?.trim();
    if (v == null || v.isEmpty) return null;
    final secs = int.tryParse(v);
    if (secs != null) return secs < 0 ? null : Duration(seconds: secs);
    try {
      final at = parseHttpDate(v);
      final diff = at.difference((now ?? DateTime.now()).toUtc());
      return diff.isNegative ? Duration.zero : diff;
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => 'ApiException($status): $message';
}

/// 토큰 보관 + 401 시 refresh 1회 재시도하는 얇은 HTTP 래퍼.
class ApiClient {
  String? accessToken;
  String? refreshToken;
  Future<void> Function(String access, String refresh)? onTokensRotated;
  void Function()? onAuthExpired;

  // 웹은 withCredentials=true인 BrowserClient(HttpOnly refresh 쿠키 송수신, BL-47).
  final http.Client _http = createHttpClient();

  Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('${AppConfig.apiBase}/api/v1$path').replace(queryParameters: q);

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
      };

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) =>
      _send(() => _http.get(_u(path, query), headers: _headers));

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) =>
      _send(() => _http.post(_u(path), headers: _headers, body: jsonEncode(body)));

  Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> body) =>
      _send(() => _http.patch(_u(path), headers: _headers, body: jsonEncode(body)));

  Future<Map<String, dynamic>> put(String path, Map<String, dynamic> body) =>
      _send(() => _http.put(_u(path), headers: _headers, body: jsonEncode(body)));

  Future<Map<String, dynamic>> delete(String path) =>
      _send(() => _http.delete(_u(path), headers: _headers));

  /// Authorization 헤더와 함께 바이트를 받는다 (사진 등 바이너리 엔드포인트).
  /// 401 시 refresh 1회 재시도. 실패 시 null 반환.
  Future<Uint8List?> getBytes(String path) async {
    Map<String, String> authHeaders() => {
          if (accessToken != null) 'Authorization': 'Bearer $accessToken',
        };
    var res = await _http.get(_u(path), headers: authHeaders());
    // 웹은 refresh 토큰이 로컬에 없고 HttpOnly 쿠키에 있으므로 refreshToken==null이어도 시도.
    if (res.statusCode == 401 && (refreshToken != null || kIsWeb)) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        res = await _http.get(_u(path), headers: authHeaders());
      } else {
        onAuthExpired?.call();
        return null;
      }
    }
    if (res.statusCode == 200) return res.bodyBytes;
    return null;
  }

  /// multipart/form-data 업로드 (사진 업로드). Authorization 헤더 포함.
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<int> bytes,
    required String filename,
    String field = 'file',
    String? contentType,
  }) async {
    final req = http.MultipartRequest('POST', _u(path));
    if (accessToken != null) {
      req.headers['Authorization'] = 'Bearer $accessToken';
    }
    // Content-Type 미지정 시 서버가 application/octet-stream으로 받아 415가 난다.
    // 호출부가 실제 mime을 넘기면 파일별 Content-Type을 지정한다.
    MediaType? mt;
    if (contentType != null && contentType.isNotEmpty) {
      try {
        mt = MediaType.parse(contentType);
      } catch (_) {
        mt = null;
      }
    }
    req.files.add(http.MultipartFile.fromBytes(field, bytes,
        filename: filename, contentType: mt));
    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, utf8.decode(res.bodyBytes),
          headers: res.headers);
    }
    if (res.body.isEmpty) return <String, dynamic>{};
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  /// WS 재연결 등에서 토큰을 선제적으로 갱신할 때 사용 (4401 복구).
  Future<bool> ensureRefreshed() => _tryRefresh();

  Future<Map<String, dynamic>> _send(
      Future<http.Response> Function() request) async {
    var res = await request();
    // 웹은 refresh 토큰이 로컬에 없고 HttpOnly 쿠키에 있으므로 refreshToken==null이어도 시도.
    if (res.statusCode == 401 && (refreshToken != null || kIsWeb)) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        res = await request();
      } else {
        onAuthExpired?.call();
      }
    }
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, utf8.decode(res.bodyBytes),
          headers: res.headers);
    }
    // 빈 본문(204/빈 200)은 새 가변 맵을 반환한다. const {}를 돌려주면 호출부가
    // 결과를 mutate할 때 web(dart2js)에서 "Unsupported operation: ... immutable"로
    // 터질 수 있다(모바일 VM은 관대해 웹에서만 재현되는 함정).
    if (res.body.isEmpty) return <String, dynamic>{};
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  Future<bool> _tryRefresh() async {
    try {
      // BL-47: 웹은 use_cookie=true로 보내 refresh 토큰을 HttpOnly 쿠키로 회전받는다
      // (body로 토큰을 노출하지 않음). 저장된 refreshToken이 있으면(모바일, 또는 웹의
      // 레거시 저장분 마이그레이션) 함께 실어 보낸다.
      final body = <String, dynamic>{};
      if (kIsWeb) body['use_cookie'] = true;
      if (refreshToken != null) body['refresh_token'] = refreshToken;
      final res = await _http.post(
        _u('/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      if (res.statusCode != 200) return false;
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      accessToken = j['access_token'] as String;
      // 웹(쿠키 방식)은 응답 body에 refresh_token이 없다(쿠키로 회전). 있으면(모바일) 갱신.
      final r = j['refresh_token'];
      if (r is String) refreshToken = r;
      await onTokensRotated?.call(accessToken!, refreshToken ?? '');
      return true;
    } catch (_) {
      return false;
    }
  }
}
