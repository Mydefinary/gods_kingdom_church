import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'secure_token_store.dart';

/// 앱 잠금(BL-28/29) 설정의 영속 저장소.
///
/// 보관 항목:
///  - enabled: 앱 잠금 사용 여부(기본 OFF).
///  - biometricEnabled: 생체 인증 사용 여부(기본 ON — 가능 시 우선 시도).
///  - graceSeconds: 백그라운드 → 포그라운드 복귀 시 이 시간 이내면 잠금 생략.
///  - pinHash/pinSalt: PIN(4~6자리)의 솔트 해시. **평문 저장 금지** — SHA-256(salt+pin).
///
/// PIN과 잠금 설정은 토큰처럼 보안 저장소에 둔다(웹은 prefs 폴백).
class AppLockStore {
  AppLockStore({TokenBackend? backend})
      : _backend = backend ?? (kIsWeb ? _prefsBackend() : _secureBackend());

  static TokenBackend _secureBackend() => _SecureKvBackend();
  static TokenBackend _prefsBackend() => _PrefsKvBackend();

  static const _kEnabled = 'app_lock_enabled';
  static const _kBiometric = 'app_lock_biometric';
  static const _kGrace = 'app_lock_grace_seconds';
  static const _kPinHash = 'app_lock_pin_hash';
  static const _kPinSalt = 'app_lock_pin_salt';

  final TokenBackend _backend;

  Future<AppLockConfig> load() async {
    final enabled = (await _backend.read(_kEnabled)) == '1';
    final bioRaw = await _backend.read(_kBiometric);
    // 미설정이면 기본 ON(생체 우선). 명시적 '0'일 때만 OFF.
    final biometric = bioRaw == null ? true : bioRaw == '1';
    final graceRaw = await _backend.read(_kGrace);
    final grace = int.tryParse(graceRaw ?? '') ?? 30;
    final pinHash = await _backend.read(_kPinHash);
    return AppLockConfig(
      enabled: enabled,
      biometricEnabled: biometric,
      graceSeconds: grace,
      hasPin: pinHash != null && pinHash.isNotEmpty,
    );
  }

  Future<void> setEnabled(bool value) =>
      _backend.write(_kEnabled, value ? '1' : '0');

  Future<void> setBiometricEnabled(bool value) =>
      _backend.write(_kBiometric, value ? '1' : '0');

  Future<void> setGraceSeconds(int seconds) =>
      _backend.write(_kGrace, '$seconds');

  /// PIN을 솔트와 함께 SHA-256 해시로 저장(평문 미저장).
  Future<void> setPin(String pin) async {
    final salt = _randomSalt();
    final hash = hashPin(pin, salt);
    await _backend.write(_kPinSalt, salt);
    await _backend.write(_kPinHash, hash);
  }

  /// 입력 PIN이 저장된 해시와 일치하는지 검증.
  Future<bool> verifyPin(String pin) async {
    final salt = await _backend.read(_kPinSalt);
    final stored = await _backend.read(_kPinHash);
    if (salt == null || stored == null) return false;
    return hashPin(pin, salt) == stored;
  }

  Future<void> clearPin() async {
    await _backend.delete(_kPinHash);
    await _backend.delete(_kPinSalt);
  }

  /// 잠금 전체 해제(설정 OFF + PIN 제거).
  Future<void> disableAll() async {
    await setEnabled(false);
    await clearPin();
  }

  /// SHA-256(salt + pin) → hex. 솔트로 레인보우 테이블 방지.
  static String hashPin(String pin, String salt) {
    final bytes = utf8.encode('$salt:$pin');
    return sha256.convert(bytes).toString();
  }

  static String _randomSalt() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64Url.encode(bytes);
  }
}

/// 앱 잠금 설정 스냅샷(불변).
class AppLockConfig {
  final bool enabled;
  final bool biometricEnabled;
  final int graceSeconds;
  final bool hasPin;

  const AppLockConfig({
    this.enabled = false,
    this.biometricEnabled = true,
    this.graceSeconds = 30,
    this.hasPin = false,
  });

  AppLockConfig copyWith({
    bool? enabled,
    bool? biometricEnabled,
    int? graceSeconds,
    bool? hasPin,
  }) =>
      AppLockConfig(
        enabled: enabled ?? this.enabled,
        biometricEnabled: biometricEnabled ?? this.biometricEnabled,
        graceSeconds: graceSeconds ?? this.graceSeconds,
        hasPin: hasPin ?? this.hasPin,
      );
}

class _SecureKvBackend implements TokenBackend {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class _PrefsKvBackend implements TokenBackend {
  @override
  Future<String?> read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  @override
  Future<void> delete(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}
