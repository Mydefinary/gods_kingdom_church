import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/i18n/locale_controller.dart';
import '../core/models/models.dart';
import '../core/share/share_intent.dart';
import '../features/chat/chat_list_screen.dart';
import '../features/chat/chat_room_screen.dart';

/// 반응형 셸: 좁으면(모바일) 목록→방 push, 넓으면(데스크톱) 2패널.
/// 하단 네비 분리에 따라 사람/비서 모드로 각각 렌더된다([mode]).
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, this.mode = ChatListMode.all});

  /// 표시할 대화 종류(사람=people / 비서=bots / 전체=all).
  final ChatListMode mode;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  Conversation? _selected;
  StreamSubscription<String>? _noticeSub;

  @override
  void initState() {
    super.initState();
    // 공유 시트 전송 결과를 스낵바로 표시
    _noticeSub = ref.read(shareIntentProvider).notices.stream.listen((msg) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    });
  }

  @override
  void dispose() {
    _noticeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;

        final l10n = context.l10n;

        if (!wide) {
          return ChatListScreen(
            mode: widget.mode,
            onOpen: (c) => context.push(
              '/chat/${c.id}',
              extra: c.title ?? (c.isBotDm ? l10n.chatListBotNameAi : l10n.chatListConversation),
            ),
          );
        }

        return Row(
          children: [
            SizedBox(
              width: 340,
              child: ChatListScreen(
                mode: widget.mode,
                selectedId: _selected?.id,
                onOpen: (c) => setState(() => _selected = c),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: _selected == null
                  ? Center(child: Text(l10n.chatListSelectConversation))
                  : ChatRoomScreen(
                      key: ValueKey(_selected!.id),
                      conversationId: _selected!.id,
                      title: _selected!.title ??
                          (_selected!.isBotDm ? l10n.chatListBotNameAi : l10n.chatListConversation),
                    ),
            ),
          ],
        );
      },
    );
  }
}
