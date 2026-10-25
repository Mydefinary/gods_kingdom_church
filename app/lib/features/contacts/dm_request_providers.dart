import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';

/// 받은 대화 요청(pending) 목록.
final incomingRequestsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref
      .read(apiClientProvider)
      .get('/dm-requests/incoming', query: {'status': 'pending'});
  return [
    for (final r in res['requests'] as List) (r as Map).cast<String, dynamic>()
  ];
});

/// 보낸 대화 요청 목록(전체).
final outgoingRequestsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/dm-requests/outgoing');
  return [
    for (final r in res['requests'] as List) (r as Map).cast<String, dynamic>()
  ];
});

/// 미처리 받은 요청 수 — 배지용. 홈/프로필에서 watch.
final incomingRequestCountProvider =
    FutureProvider.autoDispose<int>((ref) async {
  final res = await ref.read(apiClientProvider).get('/dm-requests/incoming/count');
  return (res['count'] as num?)?.toInt() ?? 0;
});
