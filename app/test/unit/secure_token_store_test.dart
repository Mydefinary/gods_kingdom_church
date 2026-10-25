// ──────────────────────────────────────────────
// secure_token_store_test.dart
//
// 자동 로그인 토큰 보관소(BL-27) 검증:
//  - write/read/clear 왕복.
//  - 보안 저장소가 비어 있을 때 레거시 SharedPreferences 토큰을 1회 이관하고
//    prefs에서 제거(보안 저장소 승격).
//  - 보안 저장소에 이미 있으면 레거시를 덮어쓰지 않음.
// ──────────────────────────────────────────────
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/secure_token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('write/read/clear 왕복', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SecureTokenStore(backend: InMemoryTokenBackend());

    await store.write(access: 'a1', refresh: 'r1');
    var t = await store.read();
    expect(t.access, 'a1');
    expect(t.refresh, 'r1');

    await store.clear();
    t = await store.read();
    expect(t.access, isNull);
    expect(t.refresh, isNull);
  });

  test('레거시 prefs 토큰을 보안 저장소로 1회 이관 후 prefs 제거', () async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'legacy-a',
      'refresh_token': 'legacy-r',
    });
    final backend = InMemoryTokenBackend();
    final store = SecureTokenStore(backend: backend);

    final t = await store.read();
    expect(t.access, 'legacy-a');
    expect(t.refresh, 'legacy-r');

    // 보안 저장소로 이관됨.
    expect(backend.store['refresh_token'], 'legacy-r');
    // prefs에서는 제거됨.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_token'), isNull);
    expect(prefs.getString('refresh_token'), isNull);
  });

  test('보안 저장소에 이미 토큰이 있으면 레거시로 덮어쓰지 않음', () async {
    SharedPreferences.setMockInitialValues({
      'access_token': 'legacy-a',
      'refresh_token': 'legacy-r',
    });
    final backend = InMemoryTokenBackend()
      ..store['access_token'] = 'secure-a'
      ..store['refresh_token'] = 'secure-r';
    final store = SecureTokenStore(backend: backend);

    final t = await store.read();
    expect(t.refresh, 'secure-r'); // 레거시로 안 바뀜.
  });

  test('백엔드 read 예외 시 read()는 (null, null) 반환하고 throw 안 함', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SecureTokenStore(backend: _ThrowingTokenBackend());

    final t = await store.read();
    expect(t.access, isNull);
    expect(t.refresh, isNull);
  });
}

/// read 시 항상 예외를 던지는 가짜 백엔드 — read() 복원력 검증용.
class _ThrowingTokenBackend implements TokenBackend {
  @override
  Future<String?> read(String key) async => throw Exception('boom');

  @override
  Future<void> write(String key, String value) async =>
      throw Exception('boom');

  @override
  Future<void> delete(String key) async => throw Exception('boom');
}
