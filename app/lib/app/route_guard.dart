import '../core/auth/auth_controller.dart';
import '../core/auth/roles.dart';
import '../features/assistant/ask_church_entry.dart';
import '../features/public/public_menu.dart';

/// go_router redirect 규칙(라우터 가드, FR-AUTH-06의 UI 쪽 검사).
///
/// 순수 함수로 분리해 웹/앱 × 비로그인/대기/거절/승인/역할 조합을 단위 테스트한다.
/// 반환값: 이동할 경로(redirect) 또는 null(그대로 진입).
///
/// | 상태 | 웹(Flutter 웹) | 네이티브 앱 |
/// |---|---|---|
/// | 비로그인 | 공개 메뉴 5개 + 로그인 | 로그인 게이트 |
/// | 승인 대기·거절 | 공개 메뉴 + 가입 상태 화면 | 가입 상태 화면만 |
/// | 승인 교인 | 공개 메뉴 + 교인 공간(메신저 제외, Q18) | 하단 탭 5개 |
///
/// `/ask`(교회에 물어보기)는 모든 상태·웹/앱에서 허용한다.
///
/// 서버가 최종 판단자다. 여기서 막아도 API가 다시 검사한다.
String? churchRedirect({
  required AuthState auth,
  required bool isWeb,
  required Uri uri,
  required String location,
}) {
  final loc = location;

  // auth 복원 중 — 스플래시로.
  if (auth.loading) {
    return loc == '/splash' ? null : '/splash';
  }

  // 로그인 여부와 무관한 공개 라우트(비밀번호 재설정 메일 링크·약관 전문·
  // "교회에 물어보기" 챗봇). 챗봇은 네이티브 앱의 로그인 게이트에서도 예외로 연다.
  final isPublicAuthRoute = loc == '/forgot-password' ||
      loc.startsWith('/auth/reset-password') ||
      loc.startsWith('/legal/') ||
      loc == askChurchPath;
  if (isPublicAuthRoute) return null;

  // 공개 메뉴(웹에서만 비로그인 허용).
  final isPublicContent = isWeb && publicMenuPaths.contains(loc);

  if (!auth.loggedIn) {
    if (loc == '/login') return null;
    if (isWeb) {
      if (loc == '/' || loc == '/splash') return publicHomePath;
      if (isPublicContent) return null;
    }
    // 그 외 → 로그인. 원래 가려던 경로(딥링크)는 from 쿼리에 보존한다.
    final target = uri.toString();
    if (target == '/' || target == '/home' || loc == '/splash' || loc == '/approval') {
      return '/login';
    }
    return '/login?from=${Uri.encodeComponent(target)}';
  }

  // 로그인했지만 승인 전(대기·거절) — 방문자 권한.
  if (!auth.approvedMember) {
    if (isWeb && (loc == '/' || isPublicContent)) {
      return loc == '/' ? publicHomePath : null;
    }
    return loc == '/approval' ? null : '/approval';
  }

  // ---- 승인 교인 ----
  if (loc == '/login') {
    final from = uri.queryParameters['from'];
    return _safeFrom(from) ?? '/home';
  }
  if (loc == '/' || loc == '/splash' || loc == '/approval') return '/home';
  if (isPublicContent) return null;

  // 메신저는 앱 전용(PRD Q18 확정 전까지) — 웹에서는 경로 차단.
  if (isWeb && (loc == '/chat' || loc.startsWith('/chat/'))) return '/home';

  final a = auth.access;
  if (loc.startsWith('/admin') && !canAccessAdminConsole(a)) return '/home';
  if (loc == '/full-members' && !canAccessFullMemberSpace(a)) return '/home';
  if ((loc == '/members' || loc.startsWith('/members/')) && !canManageDirectory(a)) {
    return '/home';
  }
  return null;
}

/// 로그인 후 복귀 경로 검증 — 앱 내부 절대경로만 허용(오픈 리다이렉트 방지).
String? _safeFrom(String? from) {
  if (from == null || from.isEmpty) return null;
  if (!from.startsWith('/') || from.startsWith('//')) return null;
  if (from == '/login' || from.startsWith('/login?')) return null;
  return from;
}
