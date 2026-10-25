import 'package:cloudflare_turnstile/cloudflare_turnstile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/config.dart';
import '../../core/i18n/locale_controller.dart';

/// 비밀번호를 잊었을 때 — 이메일을 입력하면 재설정 링크를 메일로 보낸다.
/// 보안(enumeration 방지)상 가입 여부와 무관하게 항상 "보냈다" 안내를 보여준다.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  String? _error;
  String? _turnstileToken;

  Future<void> _submit() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = context.l10n.forgotPasswordInvalidEmail);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authProvider.notifier)
          .forgotPassword(email, turnstileToken: _turnstileToken);
      if (mounted) setState(() => _sent = true);
    } catch (_) {
      // 서버는 enumeration 방지로 동일 응답 — 네트워크 오류만 별도 안내.
      if (mounted) setState(() => _error = context.l10n.forgotPasswordRetry);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.forgotPasswordTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _sent ? _sentView(context) : _formView(context),
          ),
        ),
      ),
    );
  }

  Widget _formView(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.lock_reset, size: 48),
        const SizedBox(height: 12),
        Text(
          context.l10n.forgotPasswordPrompt,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.forgotPasswordEmailIsId,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.outline,
              ),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _email,
          decoration: InputDecoration(labelText: context.l10n.loginEmailLabel),
          keyboardType: TextInputType.emailAddress,
          onSubmitted: (_) => _submit(),
        ),
        if (AppConfig.turnstileSiteKey.isNotEmpty) ...[
          const SizedBox(height: 12),
          Center(
            child: CloudflareTurnstile(
              siteKey: AppConfig.turnstileSiteKey,
              baseUrl: AppConfig.turnstileBaseUrl,
              onTokenReceived: (token) =>
                  setState(() => _turnstileToken = token),
              onTokenExpired: () => setState(() => _turnstileToken = null),
            ),
          ),
        ],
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
              : Text(context.l10n.forgotPasswordSend),
        ),
        TextButton(
          onPressed: () => context.go('/login'),
          child: Text(context.l10n.authBackToLogin),
        ),
      ],
    );
  }

  Widget _sentView(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.mark_email_read_outlined, size: 48),
        const SizedBox(height: 16),
        Text(
          context.l10n.forgotPasswordSentTitle,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.forgotPasswordSentBody,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => context.go('/login'),
          child: Text(context.l10n.authBackToLogin),
        ),
      ],
    );
  }
}
