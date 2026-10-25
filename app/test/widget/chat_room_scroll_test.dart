import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/models/models.dart';
import 'package:church_app/features/chat/chat_providers.dart';
import 'package:church_app/features/chat/chat_room_screen.dart';

import '../helpers/l10n_app.dart';

/// 채팅방 진입 시 최신(맨 아래) 메시지가 곧바로 보여야 한다는 회귀 테스트.
/// (이전: 초기 오프셋이 top(0)이라 가장 오래된 메시지가 먼저 보였다.)
void main() {
  const convId = 'c1';

  Message msg(int i) => Message(
        id: 'm${i.toString().padLeft(4, '0')}',
        conversationId: convId,
        sender: const Sender(id: 'other', kind: 'user', nickname: '상대'),
        content: {'type': 'text', 'text': '메시지 $i'},
        createdAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
      );

  // 화면을 넘치도록 충분히 많은 메시지(오래된 → 최신 순).
  final messages = [for (var i = 0; i < 60; i++) msg(i)];

  Widget build() {
    return ProviderScope(
      overrides: [
        chatRoomProvider(convId).overrideWith(() => _FakeChatRoom(messages)),
        conversationsProvider.overrideWith(() => _FakeConversations()),
      ],
      child: L10nApp(
        home: const ChatRoomScreen(conversationId: convId, title: '대화'),
      ),
    );
  }

  testWidgets('방 진입 시 최신 메시지(맨 아래)가 보이고 가장 오래된 메시지는 안 보인다', (tester) async {
    tester.view.physicalSize = const Size(600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    final scrollable = find.descendant(
      of: find.byType(ChatRoomScreen),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable.first).position;

    // 맨 아래(최신)로 점프되어 있어야 한다.
    expect(position.pixels, position.maxScrollExtent,
        reason: '초기 스크롤이 최신(maxScrollExtent)에 있어야 함');
    expect(position.maxScrollExtent, greaterThan(0),
        reason: '메시지가 화면을 넘쳐 스크롤이 생겨야 테스트가 유효함');

    // 최신 메시지는 보이고, 가장 오래된 메시지는 화면 밖.
    expect(find.text('메시지 59'), findsOneWidget);
    expect(find.text('메시지 0'), findsNothing);
  });
}

class _FakeChatRoom extends ChatRoomNotifier {
  _FakeChatRoom(this._messages) : super('c1');
  final List<Message> _messages;

  @override
  Future<List<Message>> build() async => _messages;
}

class _FakeConversations extends ConversationsNotifier {
  @override
  Future<List<Conversation>> build() async => const [
        Conversation(id: 'c1', type: 'dm', title: '대화'),
      ];
}
