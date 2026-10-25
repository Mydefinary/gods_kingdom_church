import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/auth/auth_controller.dart';
import '../features/admin/admin_templates_screen.dart';
import '../features/assistants/assistant_directory_screen.dart';
import '../features/assistants/assistant_market_screen.dart';
import '../features/assistants/assistant_settings_screen.dart';
import '../features/assistants/connections_screen.dart';
import '../features/auth/app_lock_settings_screen.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/reset_password_screen.dart';
import '../features/billing/billing_screen.dart';
import '../features/chat/chat_list_screen.dart';
import '../features/chat/chat_room_screen.dart';
import '../features/chat/message_search_screen.dart';
import '../features/chat/notes_screen.dart';
import '../features/contacts/card_edit_screen.dart';
import '../features/contacts/dm_requests_screen.dart';
import '../features/contacts/group_members_screen.dart';
import '../features/contacts/group_create_screen.dart';
import '../features/contacts/new_chat_screen.dart';
import '../features/contacts/qr_card_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/home/home_dashboard_screen.dart';
import '../features/legal/legal_screen.dart';
import '../features/profile/blocks_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/profile/settings_screen.dart';
import '../features/records/family_screen.dart';
import '../features/records/family_share_screen.dart';
import '../features/records/family_tree_screen.dart';
import '../features/records/health_screen.dart';
import '../features/records/records_hub_screen.dart';
import '../features/records/vehicles_screen.dart';
import '../features/schedule/calendar_screen.dart';
import '../features/schedule/schedule_screen.dart';
import '../features/schedule/standing_tasks_screen.dart';
import 'root_nav.dart';
import 'shell.dart';

/// 스플래시 — auth 복원(loading) 동안 표시.
class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// Riverpod의 authProvider 변화를 GoRouter의 refreshListenable로 연결하는 어댑터.
/// 로그인/로그아웃/복원완료 시 redirect를 재평가하게 만든다.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(this._ref) {
    _sub = _ref.listen<AuthState>(
      authProvider,
      (prev, next) {
        if (prev?.loggedIn != next.loggedIn || prev?.loading != next.loading) {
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
// 사람 채팅 탭 브랜치의 Navigator 키 — 채팅방/새 대화 등 세부 화면을
// 이 Navigator에 push하여 하단 NavigationBar를 유지한다.
final _chatNavKey = GlobalKey<NavigatorState>();
// 비서 채팅 탭 브랜치의 Navigator 키 — 비서 디렉터리/마켓/연결/설정 화면을
// 이 Navigator에 push하여 하단 NavigationBar를 유지한다.
final _assistantNavKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    navigatorKey: _rootNavKey,
    initialLocation: '/home',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final loc = state.matchedLocation;

      // auth 복원 중 — 스플래시로.
      if (auth.loading) {
        return loc == '/splash' ? null : '/splash';
      }

      final loggingIn = loc == '/login';
      final splashing = loc == '/splash';
      // 인증 없이도 접근 가능한 공개 라우트(비밀번호 재설정 흐름).
      // 재설정 링크는 메일에서 열리므로 로그인 여부와 무관하게 허용한다.
      // 약관 화면(/legal/*)은 회원가입 동의 흐름에서 미로그인 상태로도 열람해야
      // 하므로 공개 라우트로 둔다.
      final isPublicAuthRoute =
          loc == '/forgot-password' ||
          loc.startsWith('/auth/reset-password') ||
          loc.startsWith('/legal/');

      if (isPublicAuthRoute) return null;

      if (!auth.loggedIn) {
        // 미로그인 → 로그인 화면. 원래 가려던 경로(딥링크/북마크)를 from 쿼리에
        // 실어 보존하고, 로그인 성공 후 그 경로로 복귀시킨다.
        if (loggingIn) return null;
        final target = state.uri.toString();
        // 셸 기본 진입점(/home)으로 가던 경우는 굳이 from을 남기지 않는다.
        if (target == '/home' || target == '/') return '/login';
        return '/login?from=${Uri.encodeComponent(target)}';
      }

      // 로그인 상태에서 /login 접근 → from이 있으면 그 경로로, 없으면 홈.
      if (loggingIn) {
        final from = state.uri.queryParameters['from'];
        if (from != null && from.isNotEmpty && from != '/login') return from;
        return '/home';
      }
      // 로그인 상태에서 /splash 접근 → 홈.
      if (splashing) return '/home';
      return null;
    },
    routes: [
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

      // 5탭 보존 셸 (각 탭 state 유지 = IndexedStack).
      // 순서: 홈 / 사람 채팅 / 비서 채팅 / 기록 / 프로필.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            RootNav(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/home',
              builder: (_, _) => const HomeDashboardScreen(),
            ),
          ]),
          // 사람 채팅 탭 — dm·group 대화 목록(!isBotDm). 채팅방·새 대화 등
          // 세부 화면을 이 브랜치 Navigator에 push하여 하단 탭을 유지한다.
          // (경로는 기존 절대경로 유지: '/chat', '/new-chat'. '/chat/:id'는 root에 push)
          StatefulShellBranch(navigatorKey: _chatNavKey, routes: [
            GoRoute(
              path: '/chat',
              builder: (_, _) => const HomeShell(mode: ChatListMode.people),
            ),
            GoRoute(
              path: '/new-chat',
              builder: (_, _) => const NewChatScreen(),
              routes: [
                GoRoute(
                  path: 'group',
                  builder: (_, _) => const GroupCreateScreen(),
                ),
              ],
            ),
          ]),
          // 비서 채팅 탭 — bot_dm 대화 목록(isBotDm). 비서 디렉터리·마켓·연결·
          // 설정 화면을 이 브랜치 Navigator에 push하여 하단 탭을 유지한다.
          // ('/assistant-chat'는 비서 목록, '/assistants'(+하위)는 기존 절대경로 유지)
          StatefulShellBranch(navigatorKey: _assistantNavKey, routes: [
            GoRoute(
              path: '/assistant-chat',
              builder: (_, _) => const HomeShell(mode: ChatListMode.bots),
            ),
            GoRoute(
              path: '/assistants',
              builder: (_, _) => const AssistantDirectoryScreen(),
              routes: [
                GoRoute(
                  path: 'market',
                  builder: (_, _) => const AssistantMarketScreen(),
                ),
                GoRoute(
                  path: 'connections',
                  builder: (_, _) => const ConnectionsScreen(),
                ),
                GoRoute(
                  path: ':key/settings',
                  builder: (context, state) => AssistantSettingsScreen(
                      assistant: state.extra as Map<String, dynamic>),
                ),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/records',
              builder: (_, _) => const RecordsHubScreen(),
              routes: [
                GoRoute(
                  path: 'family',
                  // owner 쿼리 파라미터가 있으면 공유받은 가계도(읽기 전용) 열람(BL-11).
                  builder: (_, state) {
                    final owner = state.uri.queryParameters['owner'];
                    final name = state.uri.queryParameters['name'];
                    return FamilyTreeScreen(ownerId: owner, ownerName: name);
                  },
                  routes: [
                    GoRoute(
                      path: 'list',
                      builder: (_, _) => const FamilyScreen(),
                    ),
                    // 가계도 열람 공유 관리(받은/보낸 신청, 공유받은 목록).
                    GoRoute(
                      path: 'shares',
                      builder: (_, _) => const FamilyShareScreen(),
                    ),
                  ],
                ),
                GoRoute(
                  path: 'vehicles',
                  builder: (_, _) => const VehiclesScreen(),
                  routes: [
                    GoRoute(
                      path: ':id',
                      builder: (context, state) {
                        final name = state.extra as String? ?? '차량';
                        return VehicleDetailScreen(
                            vehicleId: state.pathParameters['id']!, name: name);
                      },
                    ),
                  ],
                ),
                GoRoute(
                  path: 'schedule',
                  builder: (_, _) => const ScheduleScreen(),
                  routes: [
                    GoRoute(
                      path: 'standing',
                      builder: (_, _) => const StandingTasksScreen(),
                    ),
                    GoRoute(
                      path: 'calendar',
                      builder: (_, _) => const CalendarScreen(),
                    ),
                  ],
                ),
                GoRoute(
                  path: 'health',
                  builder: (_, _) => const HealthScreen(),
                ),
              ],
            ),
          ]),
          // 프로필 탭 — 결제 화면을 이 브랜치에 push하여 하단 탭 유지.
          // 경로는 기존 절대경로 '/billing' 유지.
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/profile',
              builder: (_, _) => const ProfileScreen(),
            ),
            GoRoute(
              path: '/settings',
              builder: (_, _) => const SettingsScreen(),
            ),
            GoRoute(
              path: '/billing',
              builder: (_, _) => const BillingScreen(),
            ),
            GoRoute(
              path: '/me/dashboard',
              builder: (_, _) => const DashboardScreen(),
            ),
            // 운영자 전용 — 비서 템플릿 제작·게시(BL-16). 화면 자체가 is_admin 가드.
            GoRoute(
              path: '/admin/templates',
              builder: (_, _) => const AdminTemplatesScreen(),
            ),
            GoRoute(
              path: '/qr',
              builder: (_, _) => const QrCardScreen(),
              routes: [
                GoRoute(
                  path: 'edit',
                  builder: (_, _) => const CardEditScreen(),
                ),
              ],
            ),
            GoRoute(
              path: '/dm-requests',
              builder: (_, _) => const DmRequestsScreen(),
            ),
            GoRoute(
              path: '/blocks',
              builder: (_, _) => const BlocksScreen(),
            ),
            // 앱 잠금 설정(BL-28/29) — ON/OFF·생체·PIN·잠금 시점.
            GoRoute(
              path: '/app-lock',
              builder: (_, _) => const AppLockSettingsScreen(),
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
