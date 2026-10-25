import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/app_lock_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 앱 잠금 해제 화면(BL-29) — 생체 우선 시도 후 PIN 입력 폴백.
///
/// 동작:
///  - 진입 시 생체가 켜져 있고 가능하면 자동으로 1회 생체 인증을 시도.
///  - 실패/불가/취소 시 PIN(4~6자리) 입력으로 해제.
///  - 콘텐츠는 게이트(AppLockGate)가 가리므로 이 화면은 전체를 덮는다.
class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  final _pin = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // 첫 프레임 후 생체 자동 시도(켜져 있고 가능할 때).
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    final st = ref.read(appLockProvider);
    if (!st.biometricEnabled) return;
    await ref.read(appLockProvider.notifier).tryBiometricUnlock();
    // 성공 시 게이트가 자동으로 콘텐츠를 노출(상태 변화로 rebuild).
  }

  Future<void> _submitPin() async {
    final pin = _pin.text.trim();
    if (pin.length < 4) {
      setState(() => _error = context.l10n.appLockPinTooShort);
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await ref.read(appLockProvider.notifier).unlockWithPin(pin);
    if (!mounted) return;
    if (!ok) {
      _pin.clear();
      setState(() {
        _checking = false;
        _error = context.l10n.appLockPinMismatch;
      });
    }
    // 성공 시 게이트가 콘텐츠로 전환되므로 별도 처리 불필요.
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(appLockProvider);
    final scheme = Theme.of(context).colorScheme;
    final canBiometric = st.biometricEnabled;

    return PopScope(
      canPop: false, // 잠금 화면에서 뒤로가기로 빠져나갈 수 없게.
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline, size: 56, color: scheme.primary),
                    const SizedBox(height: 16),
                    Text(context.l10n.profileAppLockTitle,
                        style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 8),
                    Text(
                      context.l10n.appLockSubtitle,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 28),
                    TextField(
                      controller: _pin,
                      autofocus: false,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      textAlign: TextAlign.center,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      onSubmitted: (_) => _submitPin(),
                      decoration: InputDecoration(
                        labelText: context.l10n.appLockPinLabel,
                        counterText: '',
                        border: const OutlineInputBorder(),
                        errorText: _error,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _checking ? null : _submitPin,
                        child: _checking
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(context.l10n.appLockUnlock),
                      ),
                    ),
                    if (canBiometric) ...[
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: _tryBiometric,
                        icon: const Icon(Icons.fingerprint),
                        label: Text(context.l10n.appLockBiometric),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 잠금 게이트(BL-28) — [shouldGate]일 때 자식 콘텐츠를 덮어 비표시.
/// MaterialApp.builder에 끼워 라우터 콘텐츠 위에 잠금 화면을 오버레이한다.
class AppLockGate extends ConsumerWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gate = ref.watch(appLockProvider.select((s) => s.shouldGate));
    if (!gate) return child;
    // 잠금 시 콘텐츠를 완전히 가린다(콘텐츠 비표시 보장).
    return const AppLockScreen();
  }
}
