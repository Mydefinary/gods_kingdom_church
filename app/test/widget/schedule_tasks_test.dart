import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:church_app/core/models/models.dart';
import 'package:church_app/features/assistants/assistant_directory_screen.dart';
import 'package:church_app/features/billing/billing_screen.dart';
import 'package:church_app/features/chat/chat_providers.dart';
import 'package:church_app/features/schedule/schedule_providers.dart';
import 'package:church_app/features/schedule/schedule_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/l10n_app.dart';

/// 라우팅 테스트용 — refresh()가 네트워크를 타지 않는 가짜 대화목록 노티파이어.
class _FakeConversationsNotifier extends ConversationsNotifier {
  @override
  Future<List<Conversation>> build() async => <Conversation>[];

  @override
  Future<void> refresh() async {}
}

void main() {
  const bigScreen = Size(800, 1600);

  final tasks = [
    {
      'id': 't1',
      'title': '장보기',
      'due_at': '2026-06-27T01:00:00.000Z',
      'done': false,
      'done_at': null,
      'created_at': '2026-06-27T00:00:00.000Z',
    },
    {
      'id': 't2',
      'title': '청소하기',
      'due_at': null,
      'done': true,
      'done_at': '2026-06-27T05:00:00.000Z',
      'created_at': '2026-06-27T00:00:00.000Z',
    },
  ];

  Widget build({
    List<Map<String, dynamic>>? taskList,
    Map<String, dynamic>? subscription,
    List<Map<String, dynamic>>? assistants,
  }) {
    return ProviderScope(
      overrides: [
        tasksProvider.overrideWith((_) async => taskList ?? tasks),
        eventsProvider.overrideWith((_) async => <Map<String, dynamic>>[]),
        subscriptionProvider.overrideWith(
            (_) async => subscription ?? {'plan': 'free', 'max_assistants': 0}),
        assistantsProvider.overrideWith(
            (_) async => assistants ?? <Map<String, dynamic>>[]),
      ],
      child: const L10nApp(home: ScheduleScreen()),
    );
  }

  /// 라우팅 검증용 — go_router 스텁(목적지 페이지에 마커 텍스트)을 단 앱.
  /// context.push가 throw하지 않고 스텁 페이지로 이동하므로 동선을 단언할 수 있다.
  Widget buildRouted({
    required Map<String, dynamic> subscription,
    List<Map<String, dynamic>>? assistants,
  }) {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, __) => const ScheduleScreen()),
        GoRoute(
            path: '/billing',
            builder: (_, __) => const Scaffold(body: Text('BILLING_STUB'))),
        GoRoute(
            path: '/assistants',
            builder: (_, __) => const Scaffold(body: Text('ASSISTANTS_STUB'))),
        GoRoute(
            path: '/chat/:id',
            builder: (_, s) => Scaffold(body: Text('CHAT_STUB_${s.pathParameters['id']}'))),
      ],
    );
    return ProviderScope(
      overrides: [
        tasksProvider.overrideWith((_) async => tasks),
        eventsProvider.overrideWith((_) async => <Map<String, dynamic>>[]),
        subscriptionProvider.overrideWith((_) async => subscription),
        assistantsProvider
            .overrideWith((_) async => assistants ?? <Map<String, dynamic>>[]),
        conversationsProvider.overrideWith(_FakeConversationsNotifier.new),
      ],
      child: MaterialApp.router(
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
  }

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(w);
    await tester.pumpAndSettle();
  }

  testWidgets('완료 항목은 사라지지 않고 완료 섹션에 남는다', (tester) async {
    await pump(tester, build());
    // 미완료·완료 둘 다 화면에 보인다
    expect(find.text('장보기'), findsOneWidget);
    expect(find.text('청소하기'), findsOneWidget);
    // 완료 섹션 라벨(개수 1) 표시
    expect(find.textContaining('완료한 일'), findsOneWidget);
  });

  testWidgets('오늘/이번 주 세그먼트 토글 노출', (tester) async {
    await pump(tester, build());
    expect(find.text('오늘'), findsOneWidget);
    expect(find.text('이번 주'), findsOneWidget);
  });

  testWidgets('미완료 항목에 연기 버튼(update 아이콘) 노출, 완료엔 없음', (tester) async {
    await pump(tester, build());
    // 미완료 1건만 연기 버튼
    expect(find.byIcon(Icons.update), findsOneWidget);
  });

  testWidgets('미완료가 없고 완료만 있으면 모두 완료 안내', (tester) async {
    final onlyDone = [
      {
        'id': 't9',
        'title': '끝낸일',
        'due_at': null,
        'done': true,
        'done_at': '2026-06-27T05:00:00.000Z',
        'created_at': '2026-06-27T00:00:00.000Z',
      },
    ];
    await pump(tester, build(taskList: onlyDone));
    expect(find.textContaining('모두 끝냈어요'), findsOneWidget);
    expect(find.text('끝낸일'), findsOneWidget);
  });

  testWidgets('무료 사용자가 일정 추가 FAB를 누르면 폼 대신 결제로 라우팅(구독 게이트)',
      (tester) async {
    await pump(
        tester,
        buildRouted(subscription: {'plan': 'free', 'max_assistants': 0}));
    // FAB(일정 추가) 탭
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    // 수동 이벤트 폼 다이얼로그는 열리지 않아야 한다.
    expect(find.byType(AlertDialog), findsNothing);
    // 결제 화면으로 이동한다.
    expect(find.text('BILLING_STUB'), findsOneWidget);
  });

  testWidgets('유료 사용자가 FAB를 누르면 폼 대신 일정 비서 채팅으로 라우팅',
      (tester) async {
    await pump(
      tester,
      buildRouted(
        subscription: {'plan': 'single', 'max_assistants': 1},
        assistants: [
          {
            'key': 'schedule',
            'name': '일정 비서',
            'is_main': false,
            'conversation_id': 'conv-1',
            'emoji': '📅',
            'description': '일정',
            'avatar_url': null,
          },
        ],
      ),
    );
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    // 수동 이벤트 폼 다이얼로그는 열리지 않아야 한다(비서 경로).
    expect(find.byType(AlertDialog), findsNothing);
    // 해당 대화 채팅으로 이동한다.
    expect(find.text('CHAT_STUB_conv-1'), findsOneWidget);
  });

  testWidgets('보조 동선: 앱바 직접 입력 버튼은 수동 이벤트 폼을 연다', (tester) async {
    await pump(tester, build());
    await tester.tap(find.byIcon(Icons.edit_calendar));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });
}
