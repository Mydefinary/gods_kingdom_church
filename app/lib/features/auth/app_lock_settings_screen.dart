import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/app_lock_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 앱 잠금 설정 화면(BL-28/29):
///  - 앱 잠금 ON/OFF(켜면 PIN 등록 필요)
///  - 생체 인증 사용 토글
///  - PIN 변경
///  - grace(즉시 잠금 ~ N초 이내 복귀 시 잠금 생략) 선택
class AppLockSettingsScreen extends ConsumerWidget {
  const AppLockSettingsScreen({super.key});

  static const _graceOptions = [0, 30, 60, 300];

  String _graceLabel(BuildContext context, int s) {
    if (s == 0) return context.l10n.appLockGraceImmediate;
    if (s < 60) return context.l10n.appLockGraceSeconds(s);
    final m = s ~/ 60;
    return context.l10n.appLockGraceMinutes(m);
  }

  Future<void> _toggleEnabled(
      BuildContext context, WidgetRef ref, bool value) async {
    final notifier = ref.read(appLockProvider.notifier);
    if (value) {
      // 켤 때는 PIN 등록을 먼저 받는다.
      final pin = await _promptPin(context,
          title: context.l10n.appLockRegisterPinTitle);
      if (pin == null) return;
      await notifier.enableWithPin(pin);
      if (context.mounted) _snack(context, context.l10n.appLockEnabled);
    } else {
      final ok = await _confirm(context,
          title: context.l10n.appLockDisableTitle,
          message: context.l10n.appLockDisableBody);
      if (ok != true) return;
      await notifier.disable();
      if (context.mounted) _snack(context, context.l10n.appLockDisabled);
    }
  }

  Future<void> _changePin(BuildContext context, WidgetRef ref) async {
    final pin =
        await _promptPin(context, title: context.l10n.appLockChangePinTitle);
    if (pin == null) return;
    await ref.read(appLockProvider.notifier).changePin(pin);
    if (context.mounted) _snack(context, context.l10n.appLockPinChanged);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(appLockProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.profileAppLockTitle)),
      body: st.loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.lock_outline),
                  title: Text(context.l10n.appLockUseToggle),
                  subtitle: Text(context.l10n.appLockUseSubtitle),
                  value: st.enabled,
                  onChanged: (v) => _toggleEnabled(context, ref, v),
                ),
                if (st.enabled) ...[
                  const Divider(),
                  SwitchListTile(
                    secondary: const Icon(Icons.fingerprint),
                    title: Text(context.l10n.appLockBiometricToggle),
                    subtitle: Text(context.l10n.appLockBiometricSubtitle),
                    value: st.biometricEnabled,
                    onChanged: (v) =>
                        ref.read(appLockProvider.notifier).setBiometricEnabled(v),
                  ),
                  ListTile(
                    leading: const Icon(Icons.pin_outlined),
                    title: Text(context.l10n.appLockChangePin),
                    subtitle: Text(context.l10n.appLockPinDigits),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _changePin(context, ref),
                  ),
                  ListTile(
                    leading: const Icon(Icons.timer_outlined),
                    title: Text(context.l10n.appLockTiming),
                    subtitle: Text(_graceLabel(context, st.graceSeconds)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final picked = await showDialog<int>(
                        context: context,
                        builder: (ctx) => SimpleDialog(
                          title: Text(context.l10n.appLockTiming),
                          children: [
                            for (final s in _graceOptions)
                              ListTile(
                                title: Text(_graceLabel(context, s)),
                                trailing: s == st.graceSeconds
                                    ? const Icon(Icons.check)
                                    : null,
                                onTap: () => Navigator.pop(ctx, s),
                              ),
                          ],
                        ),
                      );
                      if (picked != null) {
                        ref
                            .read(appLockProvider.notifier)
                            .setGraceSeconds(picked);
                      }
                    },
                  ),
                ],
              ],
            ),
    );
  }
}

void _snack(BuildContext context, String msg) {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}

Future<bool?> _confirm(BuildContext context,
    {required String title, required String message}) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.l10n.commonCancel)),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.l10n.commonConfirm)),
      ],
    ),
  );
}

/// PIN 입력 + 확인 재입력 다이얼로그. 일치하는 4~6자리 PIN을 반환(취소 시 null).
Future<String?> _promptPin(BuildContext context, {required String title}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _PinDialog(title: title),
  );
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title});
  final String title;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final p = _pin.text.trim();
    final c = _confirm.text.trim();
    if (p.length < 4 || p.length > 6) {
      setState(() => _error = context.l10n.appLockPinRange);
      return;
    }
    if (p != c) {
      setState(() => _error = context.l10n.appLockPinMismatchConfirm);
      return;
    }
    Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    final fmt = [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(6),
    ];
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _pin,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: fmt,
            decoration: InputDecoration(
                labelText: context.l10n.appLockPinFieldLabel,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirm,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: fmt,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
                labelText: context.l10n.appLockPinConfirmLabel,
                border: const OutlineInputBorder(),
                errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.commonCancel)),
        FilledButton(
            onPressed: _submit, child: Text(context.l10n.commonConfirm)),
      ],
    );
  }
}
