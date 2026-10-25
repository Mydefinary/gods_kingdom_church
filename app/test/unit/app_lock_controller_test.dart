// ──────────────────────────────────────────────
// app_lock_controller_test.dart
//
// 앱 잠금 런타임(BL-28/29) 검증:
//  - 기본 OFF: 게이트 미동작.
//  - enableWithPin 후 백그라운드→grace 초과 복귀 시 잠금(게이트 ON).
//  - grace 이내 복귀는 잠금 생략.
//  - 생체 성공 시 해제, 실패 시 미해제. PIN 일치 시 해제.
//  - disable 시 잠금/설정/PIN 모두 해제.
// ──────────────────────────────────────────────
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/app_lock_controller.dart';
import 'package:church_app/core/auth/app_lock_store.dart';
import 'package:church_app/core/auth/biometric_auth.dart';
import 'package:church_app/core/auth/secure_token_store.dart';

ProviderContainer _container({
  AppLockStore? store,
  BiometricAuth? bio,
}) {
  return ProviderContainer(
    overrides: [
      appLockStoreProvider.overrideWithValue(
          store ?? AppLockStore(backend: InMemoryTokenBackend())),
      biometricAuthProvider.overrideWithValue(bio ?? FakeBiometricAuth()),
    ],
  );
}

Future<void> _settle(ProviderContainer c) async {
  // build()의 _load()가 완료되도록 마이크로태스크 흘려보냄.
  while (c.read(appLockProvider).loading) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  test('기본 OFF — 게이트 미동작, 백그라운드/복귀해도 잠기지 않음', () async {
    final c = _container();
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    n.onBackground();
    n.onForeground();
    expect(c.read(appLockProvider).shouldGate, isFalse);
  });

  test('enableWithPin 후 grace 초과 복귀 시 잠김', () async {
    final store = AppLockStore(backend: InMemoryTokenBackend());
    final c = _container(store: store);
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    await n.setGraceSeconds(0); // 즉시 잠금.
    await n.enableWithPin('1234');
    expect(c.read(appLockProvider).enabled, isTrue);
    expect(c.read(appLockProvider).locked, isFalse); // 켠 직후엔 해제 상태.

    n.onBackground();
    n.onForeground();
    expect(c.read(appLockProvider).shouldGate, isTrue);
  });

  test('grace 이내 복귀는 잠금 생략', () async {
    final c = _container();
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    await n.setGraceSeconds(300); // 5분 — 테스트 즉시 복귀는 항상 이내.
    await n.enableWithPin('1234');

    n.onBackground();
    n.onForeground();
    expect(c.read(appLockProvider).shouldGate, isFalse);
  });

  test('PIN 일치 시 해제, 불일치 시 유지', () async {
    final c = _container();
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    await n.setGraceSeconds(0);
    await n.enableWithPin('5678');
    n.lockNow();
    expect(c.read(appLockProvider).shouldGate, isTrue);

    expect(await n.unlockWithPin('0000'), isFalse);
    expect(c.read(appLockProvider).shouldGate, isTrue);

    expect(await n.unlockWithPin('5678'), isTrue);
    expect(c.read(appLockProvider).shouldGate, isFalse);
  });

  test('생체 성공 시 해제, 실패 시 미해제(PIN 폴백 여지)', () async {
    final bioOk = FakeBiometricAuth(available: true, result: true);
    final c = _container(bio: bioOk);
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    await n.enableWithPin('1234');
    n.lockNow();
    expect(await n.tryBiometricUnlock(), isTrue);
    expect(c.read(appLockProvider).shouldGate, isFalse);

    // 실패 케이스: 새 컨테이너.
    final bioFail = FakeBiometricAuth(available: true, result: false);
    final c2 = _container(bio: bioFail);
    addTearDown(c2.dispose);
    await _settle(c2);
    final n2 = c2.read(appLockProvider.notifier);
    await n2.enableWithPin('1234');
    n2.lockNow();
    expect(await n2.tryBiometricUnlock(), isFalse);
    expect(c2.read(appLockProvider).shouldGate, isTrue); // 잠금 유지.
  });

  test('생체 불가 기기는 tryBiometricUnlock가 즉시 false', () async {
    final bio = FakeBiometricAuth(available: false, result: true);
    final c = _container(bio: bio);
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    await n.enableWithPin('1234');
    n.lockNow();
    expect(await n.tryBiometricUnlock(), isFalse);
    expect(bio.authenticateCalls, 0); // 가용성 체크에서 차단.
  });

  test('disable: 잠금/설정/PIN 모두 해제', () async {
    final store = AppLockStore(backend: InMemoryTokenBackend());
    final c = _container(store: store);
    addTearDown(c.dispose);
    await _settle(c);

    final n = c.read(appLockProvider.notifier);
    await n.enableWithPin('1234');
    n.lockNow();
    await n.disable();

    final st = c.read(appLockProvider);
    expect(st.enabled, isFalse);
    expect(st.hasPin, isFalse);
    expect(st.shouldGate, isFalse);
    expect(await store.verifyPin('1234'), isFalse);
  });

  test('콜드 스타트: 설정 ON+PIN이면 시작 시 잠금', () async {
    final backend = InMemoryTokenBackend();
    final store = AppLockStore(backend: backend);
    // 사전 설정: 켜짐 + PIN 등록.
    await store.setEnabled(true);
    await store.setPin('1234');

    final c = _container(store: store);
    addTearDown(c.dispose);
    await _settle(c);

    expect(c.read(appLockProvider).shouldGate, isTrue);
  });
}
