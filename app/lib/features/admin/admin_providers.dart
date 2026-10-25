import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';

/// 현재 사용자가 운영자(어드민)인지 — /me의 is_admin 플래그 기반.
///
/// 서버 admin_emails(.env)에 등록된 사용자만 true. 어드민 화면 진입·메뉴 노출의
/// 단일 출처. /me 로딩 전·실패 시에는 false(어드민 UI 숨김 — 안전 기본값).
final isAdminProvider = Provider<bool>((ref) {
  final me = ref.watch(meProvider);
  return me.maybeWhen(
    data: (d) => d['is_admin'] == true,
    orElse: () => false,
  );
});

/// 운영자 어드민 — 전체 템플릿(미게시 포함) 목록.
/// CRUD/게시 후 invalidate(adminTemplatesProvider)로 새로고침.
final adminTemplatesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res =
      await ref.read(apiClientProvider).get('/admin/assistant-templates');
  final list = (res['templates'] as List?) ?? const [];
  return list.cast<Map<String, dynamic>>();
});

/// 어드민 도구 선택지(서버 레지스트리 유효 도구명 전체).
final adminToolsProvider =
    FutureProvider.autoDispose<List<String>>((ref) async {
  final res =
      await ref.read(apiClientProvider).get('/admin/assistant-templates/tools');
  final list = (res['tools'] as List?) ?? const [];
  return list.cast<String>();
});
