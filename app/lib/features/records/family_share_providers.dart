import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';

/// BL-11 가계도 열람 공유 — 받은/보낸 신청, 공유받은 가계도 목록.
/// 화면 진입마다 새로 불러오도록 autoDispose. 로그아웃 시 invalidate(계정 캐시 정리).
///
/// 각 항목(grant)의 공통 필드(서버 _grant_out):
///   grant_id, owner_user_id, grantee_user_id, permission,
///   status('requested'|'approved'|'revoked'), created_at, decided_at, expires_at.
/// incoming은 grantee 정보(`grantee`), outgoing/granted는 owner 정보(`owner`)를 포함.
/// user brief: {user_id, nickname, email}.

/// owner(본인)가 받은 신청 목록.
final incomingSharesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/family/shares/incoming');
  return [
    for (final s in res['shares'] as List) (s as Map).cast<String, dynamic>()
  ];
});

/// grantee(본인)가 보낸 신청 목록(상태·철회).
final outgoingSharesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/family/shares/outgoing');
  return [
    for (final s in res['shares'] as List) (s as Map).cast<String, dynamic>()
  ];
});

/// grantee(본인)가 공유받은(approved·미만료) owner 목록 — 열람 진입용.
final grantedOwnersProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/family/shares/granted');
  return [
    for (final s in res['shares'] as List) (s as Map).cast<String, dynamic>()
  ];
});

/// 가계도 열람 신청 시 연락처에서 고르기(IMP-55) — GET /contacts.
/// new_chat_screen의 contactsProvider와 동일 형태({id,user_id,nickname,alias,email})지만
/// billing/chat 등 무거운 의존을 끌어오지 않도록 records 영역에 별도 정의.
final familyContactsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/contacts');
  return [
    for (final c in res['contacts'] as List) (c as Map).cast<String, dynamic>()
  ];
});
