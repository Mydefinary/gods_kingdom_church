import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/models/models.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:church_app/features/chat/chat_providers.dart';
import 'package:church_app/features/chat/chat_room_screen.dart';

import '../helpers/l10n_app.dart';

/// IMP-24: 하단 네비 라벨이 아이콘과 항상 병행 표기되는지(테마 labelBehavior).
/// IMP-02: 일반 채팅 입력창 힌트는 비우고, 비서 DM만 짧은 안내를 노출.
void main() {
  group('IMP-24 하단 네비 라벨 병행 표기', () {
    testWidgets('NavigationBar 라벨이 alwaysShow로 표시된다', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Krds.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            bottomNavigationBar: NavigationBar(
              selectedIndex: 0,
              destinations: const [
                NavigationDestination(icon: Icon(Icons.home), label: '홈'),
                NavigationDestination(icon: Icon(Icons.chat), label: '채팅'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 테마가 labelBehavior=alwaysShow를 강제하므로 라벨 텍스트가 보인다.
      expect(find.text('홈'), findsOneWidget);
      expect(find.text('채팅'), findsOneWidget);

      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      // 위젯에서 미지정이면 테마값(alwaysShow)이 적용되어야 한다.
      expect(
        bar.labelBehavior ?? Krds.light().navigationBarTheme.labelBehavior,
        NavigationDestinationLabelBehavior.alwaysShow,
      );
    });
  });

  group('IMP-02 입력창 힌트', () {
    const convId = 'c1';

    Widget build(String type) {
      return ProviderScope(
        overrides: [
          chatRoomProvider(convId).overrideWith(() => _FakeChatRoom()),
          conversationsProvider.overrideWith(() => _FakeConversations(type)),
        ],
        child: L10nApp(
          home: const ChatRoomScreen(conversationId: convId, title: '대화'),
        ),
      );
    }

    testWidgets('일반 채팅은 힌트가 비어 있다', (tester) async {
      await tester.pumpWidget(build('dm'));
      await tester.pumpAndSettle();

      expect(find.text('메시지 입력'), findsNothing);
      expect(find.text('메시지를 입력하세요'), findsNothing);

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.hintText, isNull);
    });

    testWidgets('비서 DM은 짧은 요약 안내를 노출한다', (tester) async {
      await tester.pumpWidget(build('bot_dm'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.hintText, '링크를 보내면 요약해 드려요');
    });
  });
}

class _FakeChatRoom extends ChatRoomNotifier {
  _FakeChatRoom() : super('c1');

  @override
  Future<List<Message>> build() async => const [];
}

class _FakeConversations extends ConversationsNotifier {
  _FakeConversations(this.type);
  final String type;

  @override
  Future<List<Conversation>> build() async =>
      [Conversation(id: 'c1', type: type, title: '대화')];
}
