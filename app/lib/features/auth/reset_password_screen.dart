import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 메일의 재설정 링크(/auth/reset-password?token=...)로 진입하는 화면.
/// 토큰을 들고 새 비밀번호를 입력 → POST /auth/reset-password → 로그인 유도.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key, required this.token});

  final String? token;

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _done = false;
  String? _error;

  Future<void> _submit() async {
    final token = widget.token;
    if (token == null || token.isEmpty) {
      setState(() => _error = context.l10n.resetPasswordInvalidLink);
      return;
    }
    if (_password.text.length < 8) {
      setState(() => _error = context.l10n.resetPasswordTooShort);
      return;
    }
    if (_password.text != _confirm.text) {
      setState(() => _error = context.l10n.resetPasswordMismatch);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).resetPassword(
            token: token,
            newPassword: _password.text,
          );
      if (mounted) setState(() => _done = true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.l10n.resetPasswordFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.resetPasswordTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _done ? _doneView(context) : _formView(context),
          ),
        ),
      ),
    );
  }

  Widget _formView(BuildContext context) {
    final invalidLink = widget.token == null || widget.token!.isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.password, size: 48),
        const SizedBox(height: 12),
        if (invalidLink)
          Text(
            context.l10n.resetPasswordInvalidLinkBody,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          )
        else ...[
          Text(
            context.l10n.resetPasswordPrompt,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _password,
            decoration: InputDecoration(
                labelText: context.l10n.resetPasswordNewLabel),
            obscureText: true,
          ),
          TextField(
            controller: _confirm,
            decoration: InputDecoration(
                labelText: context.l10n.resetPasswordConfirmLabel),
            obscureText: true,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(context.l10n.resetPasswordSubmit),
          ),
        ],
        TextButton(
          onPressed: () => context.go('/login'),
          child: Text(context.l10n.authBackToLogin),
        ),
      ],
    );
  }

  Widget _doneView(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.check_circle_outline, size: 48, color: Colors.green),
        const SizedBox(height: 16),
        Text(
          context.l10n.resetPasswordDoneTitle,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.resetPasswordDoneBody,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => context.go('/login'),
          child: Text(context.l10n.resetPasswordGoLogin),
        ),
      ],
    );
  }
}
