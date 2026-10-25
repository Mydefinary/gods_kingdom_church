// ──────────────────────────────────────────────
// app_lock_store_test.dart
//
// 앱 잠금 저장소(BL-29) 검증:
//  - PIN은 평문이 아니라 솔트 해시로 저장된다(평문 미노출).
//  - 동일 PIN은 매번 다른 솔트로 다른 해시(레인보우 방지)지만 검증은 통과.
//  - 잘못된 PIN은 검증 실패. clearPin/disableAll로 제거.
//  - 기본값: enabled=false(OFF), biometric=true, grace=30.
// ──────────────────────────────────────────────
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/app_lock_store.dart';
import 'package:church_app/core/auth/secure_token_store.dart';

void main() {
  group('AppLockStore', () {
    late InMemoryTokenBackend backend;
    late AppLockStore store;

    setUp(() {
      backend = InMemoryTokenBackend();
      store = AppLockStore(backend: backend);
    });

    test('기본값: 잠금 OFF, 생체 ON, grace 30, PIN 없음', () async {
      final cfg = await store.load();
      expect(cfg.enabled, isFalse);
      expect(cfg.biometricEnabled, isTrue);
      expect(cfg.graceSeconds, 30);
      expect(cfg.hasPin, isFalse);
    });

    test('PIN은 평문으로 저장되지 않는다(해시만)', () async {
      await store.setPin('1234');
      // 백엔드 어디에도 평문 '1234'가 없어야 한다.
      final hasPlain = backend.store.values.any((v) => v.contains('1234'));
      expect(hasPlain, isFalse);
    });

    test('올바른 PIN은 검증 통과, 틀린 PIN은 실패', () async {
      await store.setPin('123456');
      expect(await store.verifyPin('123456'), isTrue);
      expect(await store.verifyPin('000000'), isFalse);
    });

    test('동일 PIN도 솔트가 달라 해시가 매번 달라진다', () async {
      await store.setPin('4321');
      final h1 = backend.store['app_lock_pin_hash'];
      await store.setPin('4321');
      final h2 = backend.store['app_lock_pin_hash'];
      expect(h1, isNotNull);
      expect(h2, isNotNull);
      expect(h1, isNot(equals(h2)));
      // 그래도 검증은 최신 해시로 통과.
      expect(await store.verifyPin('4321'), isTrue);
    });

    test('clearPin 후 검증 실패 + hasPin false', () async {
      await store.setPin('1111');
      await store.clearPin();
      expect(await store.verifyPin('1111'), isFalse);
      final cfg = await store.load();
      expect(cfg.hasPin, isFalse);
    });

    test('setEnabled/biometric/grace 영속', () async {
      await store.setEnabled(true);
      await store.setBiometricEnabled(false);
      await store.setGraceSeconds(60);
      await store.setPin('2580');
      final cfg = await store.load();
      expect(cfg.enabled, isTrue);
      expect(cfg.biometricEnabled, isFalse);
      expect(cfg.graceSeconds, 60);
      expect(cfg.hasPin, isTrue);
    });

    test('disableAll: OFF + PIN 제거', () async {
      await store.setEnabled(true);
      await store.setPin('9999');
      await store.disableAll();
      final cfg = await store.load();
      expect(cfg.enabled, isFalse);
      expect(cfg.hasPin, isFalse);
    });

    test('hashPin은 결정적(같은 salt+pin → 같은 해시)', () {
      final a = AppLockStore.hashPin('1234', 'salt');
      final b = AppLockStore.hashPin('1234', 'salt');
      final c = AppLockStore.hashPin('1234', 'other');
      expect(a, equals(b));
      expect(a, isNot(equals(c)));
    });
  });
}
