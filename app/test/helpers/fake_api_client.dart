import 'dart:typed_data';

import 'package:church_app/core/api/api_client.dart';

/// 테스트용 ApiClient. 경로 → Map 응답 맵을 생성자에서 받아
/// 실제 HTTP 대신 즉시 반환한다. 미등록 경로는 빈 Map 반환.
class FakeApiClient extends ApiClient {
  final Map<String, dynamic> Function(String path)? _router;
  final Map<String, Map<String, dynamic>> _routes;

  /// 마지막으로 POST된 (경로, 본문) — 테스트에서 전송 페이로드 검증용.
  String? lastPostPath;
  Map<String, dynamic>? lastPostBody;

  /// 호출된 DELETE 경로 누적 — 차단 해제 등 검증용.
  final List<String> deletedPaths = [];

  FakeApiClient({
    Map<String, Map<String, dynamic>> routes = const {},
    Map<String, dynamic> Function(String path)? router,
  })  : _routes = routes,
        _router = router;

  Map<String, dynamic> _respond(String path) {
    if (_router != null) return _router!(path);
    return _routes[path] ?? {};
  }

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async =>
      _respond(path);

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    lastPostPath = path;
    lastPostBody = body;
    return _respond(path);
  }

  @override
  Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> body) async =>
      _respond(path);

  @override
  Future<Map<String, dynamic>> put(String path, Map<String, dynamic> body) async =>
      _respond(path);

  @override
  Future<Map<String, dynamic>> delete(String path) async {
    deletedPaths.add(path);
    return _respond(path);
  }

  @override
  Future<Uint8List?> getBytes(String path) async => null;

  @override
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<int> bytes,
    required String filename,
    String field = 'file',
    String? contentType,
  }) async =>
      _respond(path);
}
