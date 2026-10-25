import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 이메일 미인증 사용자에게 표시하는 안내 배너 + 재발송 버튼.
/// /me 의 email_verified 가 false 일 때만 나타난다. 과한 차단 없이 안내만.
class EmailUnverifiedBanner extends ConsumerStatefulWidget {
  const EmailUnverifiedBanner({super.key});

  @override
  ConsumerState<EmailUnverifiedBanner> createState() => _EmailUnverifiedBannerState();
}

class _EmailUnverifiedBannerState extends ConsumerState<EmailUnverifiedBanner> {
  bool _sending = false;
  bool _sentOnce = false;

  Future<void> _resend() async {
    setState(() => _sending = true);
    try {
      await ref.read(authProvider.notifier).resendVerification();
      if (mounted) {
        setState(() => _sentOnce = true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.emailVerifyResent)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.emailVerifyResendFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final verified = me.maybeWhen(
      data: (m) => m['email_verified'] == true,
      orElse: () => true, // 로딩/에러 중에는 배너 숨김(깜빡임 방지)
    );
    if (verified) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Icon(Icons.mark_email_unread_outlined,
                size: 20, color: scheme.onTertiaryContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _sentOnce
                    ? context.l10n.emailVerifySentBanner
                    : context.l10n.emailVerifyBanner,
                style: TextStyle(color: scheme.onTertiaryContainer, fontSize: 13),
              ),
            ),
            const SizedBox(width: 4),
            _sending
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: SizedBox(
                        width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : TextButton(
                    onPressed: _resend,
                    child: Text(context.l10n.emailVerifyResend),
                  ),
          ],
        ),
      ),
    );
  }
}
