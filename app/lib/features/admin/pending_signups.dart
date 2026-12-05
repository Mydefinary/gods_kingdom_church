import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';

/// 가입 승인 대기 계정 한 건(`GET /api/v1/members/pending` 항목, FR-ADM-02).
///
/// 데이터 최소화: 서버가 주는 최소 필드만 담는다. [email]은 담임목사에게는 마스킹돼 온다.
class PendingSignup {
  const PendingSignup({
    required this.id,
    required this.nickname,
    this.email,
    this.createdAt,
  });

  /// 계정 id(users.id). 승인 전이라 교인(members) id가 아니다.
  final String id;
  final String nickname;
  final String? email;
  final DateTime? createdAt;

  /// 형식이 맞지 않는 항목(id 없음)은 null — 목록에서 건너뛴다.
  static PendingSignup? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'] ?? raw['user_id'];
    if (id is! String || id.isEmpty) return null;
    final nick = raw['nickname'];
    final created = raw['created_at'];
    return PendingSignup(
      id: id,
      nickname: nick is String && nick.trim().isNotEmpty ? nick.trim() : '(이름 없음)',
      email: raw['email'] is String ? raw['email'] as String : null,
      createdAt: created is String ? DateTime.tryParse(created)?.toLocal() : null,
    );
  }
}

/// 승인 대기 목록. 승인·거절 후 `ref.invalidate(pendingSignupsProvider)`로 새로고침.
final pendingSignupsProvider =
    FutureProvider.autoDispose<List<PendingSignup>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/members/pending');
  final items = res['items'];
  if (items is! List) return const [];
  return [for (final raw in items) ?PendingSignup.fromJson(raw)];
});

/// 승인·거절 호출. 권한 최종 판단은 서버(sysadmin·pastor, 감사 로그 기록)가 한다.
class PendingSignupActions {
  PendingSignupActions(this._api);
  final ApiClient _api;

  /// 승인 — 새 교인을 만들고 기본 역할(성도)을 준다. [name]은 교인 이름(비우면 닉네임).
  Future<void> approve(String userId, {String? name}) async {
    final trimmed = name?.trim();
    await _api.post('/members/$userId/approve', {
      if (trimmed != null && trimmed.isNotEmpty) 'name': trimmed,
      'roles': ['member'],
    });
  }

  /// 거절 — 계정은 방문자 권한으로 남는다.
  Future<void> reject(String userId) => _api.post('/members/$userId/reject', {});
}

final pendingSignupActionsProvider =
    Provider<PendingSignupActions>((ref) => PendingSignupActions(ref.watch(apiClientProvider)));
