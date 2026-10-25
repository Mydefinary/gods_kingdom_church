import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock_store.dart';
import 'biometric_auth.dart';

final appLockStoreProvider = Provider<AppLockStore>((_) => AppLockStore());
final biometricAuthProvider =
    Provider<BiometricAuth>((_) => LocalAuthBiometric());

/// 앱 잠금 런타임 상태(BL-28).
class AppLockState {
  /// 설정 로딩 중(첫 build 직후 잠깐).
  final bool loading;

  /// 잠금 기능 사용 여부(설정).
  final bool enabled;

  /// 생체 인증 사용(설정).
  final bool biometricEnabled;

  /// PIN 등록 여부.
  final bool hasPin;

  /// grace 기간(초).
  final int graceSeconds;

  /// 현재 잠겨 있는가(콘텐츠 비표시 트리거).
  final bool locked;

  const AppLockState({
    this.loading = true,
    this.enabled = false,
    this.biometricEnabled = true,
    this.hasPin = false,
    this.graceSeconds = 30,
    this.locked = false,
  });

  /// 게이트로 콘텐츠를 가려야 하는 상태.
  bool get shouldGate => enabled && locked;

  /// 잠금이 실효적으로 동작 가능한가(켜져 있고 PIN 또는 생체 중 하나 이상 준비).
  bool get isConfigured => enabled && hasPin;

  AppLockState copyWith({
    bool? loading,
    bool? enabled,
    bool? biometricEnabled,
    bool? hasPin,
    int? graceSeconds,
    bool? locked,
  }) =>
      AppLockState(
        loading: loading ?? this.loading,
        enabled: enabled ?? this.enabled,
        biometricEnabled: biometricEnabled ?? this.biometricEnabled,
        hasPin: hasPin ?? this.hasPin,
        graceSeconds: graceSeconds ?? this.graceSeconds,
        locked: locked ?? this.locked,
      );
}

final appLockProvider =
    NotifierProvider<AppLockController, AppLockState>(AppLockController.new);

class AppLockController extends Notifier<AppLockState> {
  AppLockStore get _store => ref.read(appLockStoreProvider);
  BiometricAuth get _bio => ref.read(biometricAuthProvider);

  /// 백그라운드 진입 시각 — grace 계산용.
  DateTime? _backgroundedAt;

  @override
  AppLockState build() {
    _load();
    return const AppLockState();
  }

  Future<void> _load() async {
    AppLockConfig cfg;
    try {
      cfg = await _store.load();
    } catch (_) {
      // 보안 저장소 접근 실패(미지원 플랫폼/플러그인 부재) → 잠금 OFF로 graceful.
      state = const AppLockState(loading: false);
      return;
    }
    // 설정이 켜져 있고 PIN이 등록돼 있으면 시작 시 잠금 상태로 진입(콜드 스타트 보호).
    final startLocked = cfg.enabled && cfg.hasPin;
    state = AppLockState(
      loading: false,
      enabled: cfg.enabled,
      biometricEnabled: cfg.biometricEnabled,
      hasPin: cfg.hasPin,
      graceSeconds: cfg.graceSeconds,
      locked: startLocked,
    );
  }

  // ── 라이프사이클(BL-28) ───────────────────────────────

  /// 앱이 백그라운드/비활성으로 갈 때 호출 — 복귀 시 grace 계산용 시각 기록.
  void onBackground() {
    if (!state.enabled) return;
    _backgroundedAt = DateTime.now();
  }

  /// 포그라운드 복귀 시 호출 — grace를 넘겼으면 잠근다.
  void onForeground() {
    if (!state.isConfigured) return;
    if (state.locked) return; // 이미 잠김.
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (since == null) return;
    final awayMs = DateTime.now().difference(since).inMilliseconds;
    if (awayMs >= state.graceSeconds * 1000) {
      state = state.copyWith(locked: true);
    }
  }

  // ── 해제(BL-29) ─────────────────────────────────────

  /// 생체 인증 시도. 성공 시 잠금 해제. 사용 불가/실패 시 false(PIN 폴백 유도).
  Future<bool> tryBiometricUnlock() async {
    if (!state.shouldGate || !state.biometricEnabled) return false;
    if (!await _bio.isAvailable()) return false;
    final ok = await _bio.authenticate(reason: 'Famulus 잠금 해제');
    if (ok) state = state.copyWith(locked: false);
    return ok;
  }

  /// PIN으로 해제. 일치 시 잠금 해제.
  Future<bool> unlockWithPin(String pin) async {
    final ok = await _store.verifyPin(pin);
    if (ok) state = state.copyWith(locked: false);
    return ok;
  }

  /// 수동 잠금(테스트·디버그·즉시 잠금용).
  void lockNow() {
    if (state.isConfigured) state = state.copyWith(locked: true);
  }

  // ── 설정 변경 ───────────────────────────────────────

  /// 앱 잠금 켜기 — PIN 등록을 동반해야 실효(설정 화면에서 PIN 먼저 받음).
  Future<void> enableWithPin(String pin) async {
    await _store.setPin(pin);
    await _store.setEnabled(true);
    state = state.copyWith(enabled: true, hasPin: true, locked: false);
  }

  /// PIN 변경(이미 켜진 상태에서 새 PIN).
  Future<void> changePin(String pin) async {
    await _store.setPin(pin);
    state = state.copyWith(hasPin: true);
  }

  /// 앱 잠금 완전 끄기(설정 OFF + PIN 삭제).
  Future<void> disable() async {
    await _store.disableAll();
    state = state.copyWith(enabled: false, hasPin: false, locked: false);
  }

  Future<void> setBiometricEnabled(bool value) async {
    await _store.setBiometricEnabled(value);
    state = state.copyWith(biometricEnabled: value);
  }

  Future<void> setGraceSeconds(int seconds) async {
    await _store.setGraceSeconds(seconds);
    state = state.copyWith(graceSeconds: seconds);
  }
}
