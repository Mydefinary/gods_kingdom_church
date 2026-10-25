import 'package:flutter/material.dart';

import '../i18n/locale_controller.dart';

/// 데이터 로딩 실패 시 오류 메시지 + 재시도 버튼을 함께 보여주는 공용 위젯.
///
/// `AsyncValue.when`의 error 브랜치에 넣어 사용한다. [onRetry]는 보통 해당
/// provider를 invalidate해 재요청을 트리거한다. 문구는 화면별 l10n을 그대로 전달.
class ErrorRetry extends StatelessWidget {
  const ErrorRetry({super.key, required this.message, required this.onRetry});

  /// 사용자에게 보여줄 오류 메시지(화면별 l10n 문구).
  final String message;

  /// 재시도 콜백 — 보통 해당 provider를 invalidate한다.
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 40, color: scheme.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: Text(context.l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
  }
}
