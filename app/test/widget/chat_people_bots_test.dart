import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/models/models.dart';
import 'package:church_app/features/chat/chat_list_screen.dart';
import 'package:church_app/features/chat/chat_room_screen.dart';
import 'package:church_app/features/chat/chat_providers.dart';

import '../helpers/l10n_app.dart';

/// Task 1: 채팅 목록 사람/비서 분리 필터.
/// Task 2: 비서 DM 채팅방 헤더·목록에 커스텀 비서명 반영.
void main() {
  const bigScreen = Size(800, 1400);

  final conversations = <Conversation>[
    const Conversation(id: 'c-person', type: 'dm', title: '김철수'),
    const Conversation(id: 'c-group', type: 'group', title: '가족방'),
    // 비서 DM: title은 서버가 effective_name(커스텀 이름 적용)으로 내려준다.
    const Conversation(id: 'c-bot', type: 'bot_dm', title: '나만의 건강 비서'),
  ];

  Widget buildList() {
    return ProviderScope(
      overrides: [
        conversationsProvider.overrideWith(() => _FakeConversations(conversations)),
      ],
      child: L10nApp(
        home: ChatListScreen(onOpen: (_) {}),
      ),
    );
  }

  testWidgets('전체 탭: 사람·그룹·비서 대화가 모두 보인다', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildList());
    await tester.pumpAndSettle();

    expect(find.text('김철수'), findsOneWidget);
    expect(find.text('가족방'), findsOneWidget);
    expect(find.text('나만의 건강 비서'), findsOneWidget);
  });

  testWidgets('사람 탭: 비서 대화는 숨고 사람·그룹만 보인다', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildList());
    await tester.pumpAndSettle();

    await tester.tap(find.text('사람'));
    await tester.pumpAndSettle();

    expect(find.text('김철수'), findsOneWidget);
    expect(find.text('가족방'), findsOneWidget);
    expect(find.text('나만의 건강 비서'), findsNothing);
  });

  testWidgets('비서 탭: 사람·그룹은 숨고 비서 대화만 보인다', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildList());
    await tester.pumpAndSettle();

    await tester.tap(find.text('비서'));
    await tester.pumpAndSettle();

    expect(find.text('나만의 건강 비서'), findsOneWidget);
    expect(find.text('김철수'), findsNothing);
    expect(find.text('가족방'), findsNothing);
  });

  testWidgets('비서 탭 빈 상태: 안내 문구 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          conversationsProvider.overrideWith(() => _FakeConversations(
                const [Conversation(id: 'c-person', type: 'dm', title: '김철수')],
              )),
        ],
        child: L10nApp(
          home: ChatListScreen(onOpen: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('비서'));
    await tester.pumpAndSettle();

    expect(find.textContaining('비서와의 대화가 아직 없어요'), findsOneWidget);
  });

  testWidgets('비서 DM 헤더: 커스텀 비서명(대화 제목)을 표시한다', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          conversationsProvider.overrideWith(() => _FakeConversations(conversations)),
          chatRoomProvider('c-bot').overrideWith(() => _FakeChatRoom('c-bot', const [])),
        ],
        child: L10nApp(
          // 라우터로 받은 정적 title이 옛 이름이어도 헤더는 최신 conv.title을 우선해야 한다.
          home: const ChatRoomScreen(conversationId: 'c-bot', title: '세바스찬'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('나만의 건강 비서'), findsOneWidget);
    expect(find.text('세바스찬'), findsNothing);
  });
}

class _FakeConversations extends ConversationsNotifier {
  _FakeConversations(this._items);
  final List<Conversation> _items;

  @override
  Future<List<Conversation>> build() async => _items;
}

class _FakeChatRoom extends ChatRoomNotifier {
  _FakeChatRoom(String convId, this._messages) : super(convId);
  final List<Message> _messages;

  @override
  Future<List<Message>> build() async => _messages;
}
