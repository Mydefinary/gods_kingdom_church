import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_controller.dart';
import '../core/platform.dart';
import '../features/admin/admin_home_screen.dart';
import '../features/admin/admin_templates_screen.dart';
import '../features/admin/pending_signups_screen.dart';
import '../features/assembly/assembly_screen.dart';
import '../features/assistant/ask_church_entry.dart';
import '../features/assistant/ask_church_screen.dart';
import '../features/auth/app_lock_settings_screen.dart';
import '../features/auth/approval_status_screen.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/reset_password_screen.dart';
import '../features/cell_groups/cell_groups_screen.dart';
import '../features/chat/chat_list_screen.dart';
import '../features/chat/chat_room_screen.dart';
import '../features/chat/group_members_screen.dart';
import '../features/chat/message_search_screen.dart';
import '../features/chat/notes_screen.dart';
import '../features/home/home_screen.dart';
import '../features/legal/legal_screen.dart';
import '../features/members/full_members_screen.dart';
import '../features/members/member_directory_screen.dart';
import '../features/prayer/prayer_screen.dart';
import '../features/profile/blocks_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/profile/settings_screen.dart';
import '../features/public/about_screen.dart';
import '../features/public/community_screen.dart';
import '../features/public/history_screen.dart';
import '../features/public/news_screen.dart';
import '../features/public/public_shell.dart';
import '../features/public/worship_screen.dart';
import 'more_screen.dart';
import 'root_nav.dart';
import 'route_guard.dart';
import 'shell.dart';

/// 스플래시 — auth 복원(loading) 동안 표시.
class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// Riverpod의 authProvider 변화를 GoRouter의 refreshListenable로 연결하는 어댑터.
/// 로그인/로그아웃/복원완료/승인 상태·역할 변경 시 redirect를 재평가하게 만든다.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(this._ref) {
    _sub = _ref.listen<AuthState>(
      authProvider,
      (prev, next) {
        if (prev?.loggedIn != next.loggedIn ||
            prev?.loading != next.loading ||
            prev?.access != next.access) {
          notifyListeners();
        }
      },
    );
  }
  final Ref _ref;
  late final ProviderSubscription<AuthState> _sub;

  @override
  void dispose() {
    _sub.close();
    super.dispose();
  }
}

final _rootNavKey = GlobalKey<NavigatorState>();
// 메신저 탭 브랜치의 Navigator 키 — 탭 안 세부 화면을 이 Navigator에 push해 하단 탭 유지.
final _chatNavKey = GlobalKey<NavigatorState>();

/// 교인 하단 탭 브랜치 순서(benchmark 5.4). RootNav가 같은 순서로 라벨을 그린다.
/// 웹에서는 메신저(index 1)를 숨긴다(앱 전용, PRD Q18).
const memberTabMessengerIndex = 1;

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);
  final isWeb = ref.read(isWebProvider);
  // context.push로 연 화면(예: /ask, /legal/*)도 브라우저 주소창에 그 경로가 보이게 한다.
  // (기본값 false면 push 후에도 주소가 이전 화면(/about 등)에 머물러 공유·새로고침이 어긋난다)
  GoRouter.optionURLReflectsImperativeAPIs = true;

  return GoRouter(
    navigatorKey: _rootNavKey,
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) => churchRedirect(
      auth: ref.read(authProvider),
      isWeb: isWeb,
      uri: state.uri,
      location: state.matchedLocation,
    ),
    routes: [
      // 루트 — redirect가 항상 공개 메뉴(/about)·로그인·홈 중 하나로 보낸다.
      GoRoute(path: '/', builder: (_, _) => const _Splash()),
      GoRoute(path: '/splash', builder: (_, _) => const _Splash()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(
        path: '/forgot-password',
        builder: (_, _) => const ForgotPasswordScreen(),
      ),
      // 메일의 재설정 링크 진입점. token 쿼리 파라미터를 받아 새 비번 입력 화면으로.
      GoRoute(
        path: '/auth/reset-password',
        builder: (_, state) =>
            ResetPasswordScreen(token: state.uri.queryParameters['token']),
      ),
      // 약관 전문(공개) — 회원가입 동의·설정에서 진입. root navigator에 push.
      GoRoute(
        path: '/legal/terms',
        parentNavigatorKey: _rootNavKey,
        builder: (_, _) => const LegalScreen(doc: LegalDoc.terms),
      ),
      GoRoute(
        path: '/legal/privacy',
        parentNavigatorKey: _rootNavKey,
        builder: (_, _) => const LegalScreen(doc: LegalDoc.privacy),
      ),
      // 교회에 물어보기(공개 AI 챗봇) — 로그인 없이 웹·앱 모두 진입. 랜딩이 직접 링크한다.
      GoRoute(
        path: askChurchPath,
        parentNavigatorKey: _rootNavKey,
        builder: (_, _) => const AskChurchScreen(),
      ),
      // 가입 승인 상태 안내(대기·거절).
      GoRoute(path: '/approval', builder: (_, _) => const ApprovalStatusScreen()),

      // 공개 메뉴 5개(Flutter 웹 비로그인 첫 화면). 앱은 redirect가 로그인 게이트로 보낸다.
      ShellRoute(
        builder: (context, state, child) =>
            PublicShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/about', builder: (_, _) => const AboutScreen()),
          GoRoute(path: '/history', builder: (_, _) => const HistoryScreen()),
          GoRoute(path: '/worship', builder: (_, _) => const WorshipScreen()),
          GoRoute(path: '/community', builder: (_, _) => const CommunityScreen()),
          GoRoute(path: '/news', builder: (_, _) => const NewsScreen()),
        ],
      ),

      // 승인 교인 전용 하단 탭 5개 셸(각 탭 state 유지 = IndexedStack).
      // 순서: 홈 / 메신저 / 기도 / 조 모임 / 더보기.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            RootNav(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
          ]),
          // 메신저 — dm·group 대화 목록. 채팅방('/chat/:id')은 root에 push(하단 탭 숨김).
          StatefulShellBranch(navigatorKey: _chatNavKey, routes: [
            GoRoute(
              path: '/chat',
              builder: (_, _) => const HomeShell(mode: ChatListMode.people),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/prayer', builder: (_, _) => const PrayerScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/cell-groups', builder: (_, _) => const CellGroupsScreen()),
          ]),
          // 더보기 — 공동의회·정회원·교적부·내 정보·설정·관리자.
          StatefulShellBranch(routes: [
            GoRoute(path: '/more', builder: (_, _) => const MoreScreen()),
            GoRoute(path: '/assembly', builder: (_, _) => const AssemblyScreen()),
            GoRoute(path: '/full-members', builder: (_, _) => const FullMembersScreen()),
            GoRoute(path: '/members', builder: (_, _) => const MemberDirectoryScreen()),
            GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen()),
            GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
            GoRoute(path: '/blocks', builder: (_, _) => const BlocksScreen()),
            // 앱 잠금 설정(BL-28/29) — ON/OFF·생체·PIN·잠금 시점.
            GoRoute(
              path: '/app-lock',
              builder: (_, _) => const AppLockSettingsScreen(),
            ),
            // 관리자 콘솔 — 담임목사·시스템 관리자(라우터 가드 + 서버 최종 검사).
            GoRoute(
              path: '/admin',
              builder: (_, _) => const AdminHomeScreen(),
              routes: [
                GoRoute(
                  path: 'templates',
                  builder: (_, _) => const AdminTemplatesScreen(),
                ),
                // 가입 승인 대기 목록(FR-ADM-02).
                GoRoute(
                  path: 'pending',
                  builder: (_, _) => const PendingSignupsScreen(),
                ),
              ],
            ),
          ]),
        ],
      ),

      // 채팅방은 전체화면(하단 탭 숨김, 카카오톡식) — root navigator에 push.
      GoRoute(
        path: '/chat/:id',
        parentNavigatorKey: _rootNavKey,
        builder: (context, state) {
          final title = state.extra as String?;
          return ChatRoomScreen(
              conversationId: state.pathParameters['id']!, title: title);
        },
        routes: [
          GoRoute(
            path: 'members',
            builder: (context, state) => GroupMembersScreen(
                conversationId: state.pathParameters['id']!,
                title: state.extra as String?),
          ),
          GoRoute(
            path: 'notes',
            builder: (context, state) => NotesScreen(
                conversationId: state.pathParameters['id']!,
                title: state.extra as String?),
          ),
          GoRoute(
            path: 'search',
            builder: (context, state) => MessageSearchScreen(
                conversationId: state.pathParameters['id']!,
                title: state.extra as String?),
          ),
        ],
      ),
    ],
  );
});
