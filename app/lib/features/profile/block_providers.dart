import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 내가 차단한 사용자 목록 (BL-26).
/// 항목: user_id · nickname · avatar_url · created_at.
final blocksProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/blocks');
  return [
    for (final b in res['blocks'] as List) (b as Map).cast<String, dynamic>()
  ];
});

/// 사용자 차단 — POST /blocks. 멱등(이미 차단이면 그대로 성공).
Future<void> blockUser(WidgetRef ref, String userId) async {
  await ref.read(apiClientProvider).post('/blocks', {'user_id': userId});
  ref.invalidate(blocksProvider);
}

/// 차단 해제 — DELETE /blocks/{user_id}. 없으면 멱등 성공.
Future<void> unblockUser(WidgetRef ref, String userId) async {
  await ref.read(apiClientProvider).delete('/blocks/$userId');
  ref.invalidate(blocksProvider);
}

/// 차단 확인 다이얼로그 → 확인 시 차단 실행 + 안내 스낵바.
/// DM 요청 항목·사용자 검색 등 "상대가 사람일 때" 메뉴에서 재사용.
Future<void> confirmAndBlock(
  BuildContext context,
  WidgetRef ref, {
  required String userId,
  required String name,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(context.l10n.blockConfirmTitle(name)),
      content: Text(context.l10n.blockConfirmBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(context.l10n.commonBlock),
        ),
      ],
    ),
  );
  if (ok != true) return;
  try {
    await blockUser(ref, userId);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.blockDone(name))));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.blockFailed('$e'))));
    }
  }
}
