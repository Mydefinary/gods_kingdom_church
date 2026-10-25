import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

/// 생체 인증(local_auth) 래퍼 — 테스트에서 가짜로 교체 가능하도록 인터페이스 분리.
abstract class BiometricAuth {
  /// 기기에 생체/기기 자격증명이 사용 가능한지.
  Future<bool> isAvailable();

  /// 생체 인증 시도. 성공 true, 실패/취소 false.
  Future<bool> authenticate({required String reason});
}

/// local_auth 기반 기본 구현. 웹은 미지원이라 항상 불가 처리.
class LocalAuthBiometric implements BiometricAuth {
  LocalAuthBiometric([LocalAuthentication? auth])
      : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) return false;
      return await _auth.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate({required String reason}) async {
    if (kIsWeb) return false;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false, // 생체 실패 시 기기 PIN/패턴 등도 허용.
          stickyAuth: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}

/// 테스트용 가짜 — 가용성·결과를 주입.
class FakeBiometricAuth implements BiometricAuth {
  bool available;
  bool result;
  int authenticateCalls = 0;

  FakeBiometricAuth({this.available = false, this.result = false});

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate({required String reason}) async {
    authenticateCalls++;
    return result;
  }
}
