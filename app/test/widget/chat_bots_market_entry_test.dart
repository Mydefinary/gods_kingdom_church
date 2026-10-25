import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:church_app/core/models/models.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:church_app/features/chat/chat_list_screen.dart';
import 'package:church_app/features/chat/chat_providers.dart';

/// IMP-26: '비서' 탭에서 비서 마켓으로 바로 진입할 수 있어야 한다.
void main() {
  const bigScreen = Size(800, 1400);

  // 비서 대화가 없는 상태(빈 상태 CTA 확인) + 사람 대화 1건.
  final peopleOnly = <Conversation>[
    const Conversation(id: 'c-person', type: 'dm', title: '김철수'),
  ];

  Widget build(List<Conversation> convs) {
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatListScreen(onOpen: (_) {}),
        ),
        GoRoute(
          path: '/assistants/market',
          builder: (_, _) =>
              const Scaffold(body: Center(child: Text('마켓 화면'))),
        ),
      ],
    );
    return ProviderScope(
      overrides: [
        conversationsProvider.overrideWith(() => _FakeConversations(convs)),
      ],
      child: MaterialApp.router(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
  }

  testWidgets('비서 탭의 마켓 버튼(앱바)은 사람 탭에는 없고 비서 탭에서 나타난다', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(build(peopleOnly));
    await tester.pumpAndSettle();

    // 기본(전체) 탭에는 마켓 추가 액션이 없다.
    expect(find.byTooltip('비서 추가 · 마켓'), findsNothing);

    await tester.tap(find.text('비서'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('비서 추가 · 마켓'), findsOneWidget);
  });

  testWidgets('비서 탭 빈 상태 CTA로 비서 마켓에 진입한다', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(build(peopleOnly));
    await tester.pumpAndSettle();

    await tester.tap(find.text('비서'));
    await tester.pumpAndSettle();

    final cta = find.text('비서 마켓 둘러보기');
    expect(cta, findsOneWidget);

    await tester.tap(cta);
    await tester.pumpAndSettle();

    expect(find.text('마켓 화면'), findsOneWidget);
  });
}

class _FakeConversations extends ConversationsNotifier {
  _FakeConversations(this._items);
  final List<Conversation> _items;

  @override
  Future<List<Conversation>> build() async => _items;
}
