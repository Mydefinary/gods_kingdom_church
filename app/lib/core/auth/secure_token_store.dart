import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 인증 토큰(access/refresh) 보관소 — 자동 로그인(BL-27)의 신뢰 기반.
///
/// 설계 의도:
///  - **secure storage 우선(전 플랫폼)**: refresh 토큰은 장기 자격증명이므로 평문이 아닌
///    flutter_secure_storage에 둔다. 모바일·데스크톱은 OS 보안 저장소(Keychain/Keystore),
///    웹은 flutter_secure_storage 웹(WebCrypto로 암호화한 localStorage)을 사용한다.
///  - **레거시 마이그레이션**: 과거 SharedPreferences('access_token'/'refresh_token')에
///    저장된 토큰(웹의 평문 prefs 포함)을 첫 read 시 secure storage로 옮기고 prefs에서
///    제거한다(기존 로그인 사용자가 재로그인 없이 보안 저장소로 승격).
///  - **복원력**: read()는 마이그레이션·백엔드 예외를 삼키고 (null, null)을 반환해
///    startup 크래시를 막는다.
///  - 테스트 주입을 위해 백엔드를 교체 가능하게 둔다.
class SecureTokenStore {
  SecureTokenStore({TokenBackend? backend})
      : _backend = backend ?? _SecureBackend();

  static const accessKey = 'access_token';
  static const refreshKey = 'refresh_token';

  final TokenBackend _backend;
  bool _migrated = false;

  /// 저장된 토큰을 읽는다. 최초 호출 시 레거시 prefs 토큰을 보안 저장소로 이관.
  Future<({String? access, String? refresh})> read() async {
    try {
      await _migrateLegacyIfNeeded();
      final access = await _backend.read(accessKey);
      final refresh = await _backend.read(refreshKey);
      return (access: access, refresh: refresh);
    } catch (_) {
      // 저장소 접근 실패는 자동 로그인 graceful 실패로 — startup 크래시 방지.
      return (access: null, refresh: null);
    }
  }

  Future<void> write({required String access, required String refresh}) async {
    await _backend.write(accessKey, access);
    await _backend.write(refreshKey, refresh);
  }

  Future<void> clear() async {
    await _backend.delete(accessKey);
    await _backend.delete(refreshKey);
    // 레거시 잔존분도 정리(로그아웃 시 완전 삭제 보장).
    await _clearLegacyPrefs();
  }

  /// 보안 저장소가 비어 있고 레거시 prefs에 토큰이 있으면 1회 이관.
  Future<void> _migrateLegacyIfNeeded() async {
    if (_migrated) return;
    _migrated = true;
    try {
      final existing = await _backend.read(refreshKey);
      if (existing != null) return; // 이미 보안 저장소에 있음.
      final prefs = await SharedPreferences.getInstance();
      final la = prefs.getString(accessKey);
      final lr = prefs.getString(refreshKey);
      if (la != null && lr != null) {
        await _backend.write(accessKey, la);
        await _backend.write(refreshKey, lr);
        await _clearLegacyPrefs();
      }
    } catch (_) {
      // 마이그레이션 실패는 자동 로그인 graceful 실패로 흘려보낸다.
    }
  }

  Future<void> _clearLegacyPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(accessKey);
      await prefs.remove(refreshKey);
    } catch (_) {}
  }
}

/// 토큰 저장 백엔드 추상화(테스트에서 in-memory 주입 가능).
abstract class TokenBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// flutter_secure_storage 백엔드(모바일·데스크톱·웹).
///
/// 웹은 WebOptions 기본값(WebCrypto로 암호화한 localStorage)을 사용한다.
class _SecureBackend implements TokenBackend {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    webOptions: WebOptions(),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// 테스트용 in-memory 백엔드.
class InMemoryTokenBackend implements TokenBackend {
  final Map<String, String> store = {};

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async => store[key] = value;

  @override
  Future<void> delete(String key) async => store.remove(key);
}
