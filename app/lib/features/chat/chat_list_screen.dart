import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/i18n/locale_controller.dart';
import '../../core/models/models.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/error_retry.dart';
import '../auth/email_unverified_banner.dart';
import 'chat_providers.dart';

/// 채팅 목록 필터/모드: 전체 / 사람 DM·그룹 / 비서 DM
enum ChatListMode { all, people, bots }

/// 마지막 메시지 미리보기 텍스트. 삭제·카드·사진을 먼저 처리하고,
/// 본문이 비었으나 답장 미리보기가 있으면 "답장: …"로 폴백한다(IMP-58).
String _previewText(BuildContext context, Message last) {
  if (last.deleted) return context.l10n.chatListDeletedMessage;
  if (last.contentType == 'card') {
    return last.card?.fallbackText ?? context.l10n.chatListCard;
  }
  if (last.contentType == 'image') {
    return last.text.isNotEmpty ? last.text : context.l10n.chatListPhoto;
  }
  if (last.contentType == 'album') {
    if (last.text.isNotEmpty) return last.text;
    return context.l10n.chatListPhotoCount(last.attachmentIds?.length ?? 0);
  }
  if (last.text.isNotEmpty) return last.text;
  final rp = last.replyPreview;
  if (rp != null && rp.text.isNotEmpty) {
    return context.l10n.chatListReplyPreview(rp.text);
  }
  return last.text;
}

class ChatListScreen extends ConsumerStatefulWidget {
  const ChatListScreen(
      {super.key,
      required this.onOpen,
      this.selectedId,
      this.mode = ChatListMode.all});

  final void Function(Conversation) onOpen;
  final String? selectedId;

  /// 고정 모드. [ChatListMode.all]이면 상단 세그먼트(전체/사람/비서)를 노출하고
  /// 사용자가 필터를 바꿀 수 있다. people/bots이면 세그먼트를 숨기고 해당
  /// 종류만 표시한다(하단 네비 분리 — 사람 채팅 / 비서 채팅).
  final ChatListMode mode;

  @override
  ConsumerState<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends ConsumerState<ChatListScreen> {
  bool _showArchived = false;
  late ChatListMode _filter = widget.mode;

  /// 고정 모드 여부 — true면 상단 세그먼트를 숨긴다.
  bool get _fixedMode => widget.mode != ChatListMode.all;

  /// 현재 필터/모드에 맞는 빈 상태 안내 문구.
  String _emptyMessage(BuildContext context) {
    if (_showArchived) return context.l10n.chatListEmptyArchived;
    switch (_filter) {
      case ChatListMode.people:
        return context.l10n.chatListEmptyPeople;
      case ChatListMode.bots:
        return context.l10n.chatListEmptyBots;
      case ChatListMode.all:
        return context.l10n.chatListEmptyAll;
    }
  }

  void _actions(Conversation c) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(c.pinned ? Icons.push_pin : Icons.push_pin_outlined),
            title: Text(c.pinned ? context.l10n.chatListPinUnpin : context.l10n.chatListPinTop),
            onTap: () {
              Navigator.pop(context);
              ref.read(conversationsProvider.notifier).setState_(c.id, pinned: !c.pinned);
            },
          ),
          ListTile(
            leading: Icon(c.muted ? Icons.notifications_off : Icons.notifications_off_outlined),
            title: Text(c.muted ? context.l10n.chatListNotifOn : context.l10n.chatListNotifMute),
            onTap: () {
              Navigator.pop(context);
              ref.read(conversationsProvider.notifier).setState_(c.id, muted: !c.muted);
            },
          ),
          ListTile(
            leading: Icon(c.archived ? Icons.unarchive_outlined : Icons.archive_outlined),
            title: Text(c.archived ? context.l10n.chatListUnarchive : context.l10n.chatListArchive),
            onTap: () {
              Navigator.pop(context);
              ref.read(conversationsProvider.notifier).setState_(c.id, archived: !c.archived);
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final conversations = ref.watch(conversationsProvider);

    return Scaffold(
      floatingActionButton: _showArchived
          ? null
          : FloatingActionButton(
              tooltip: context.l10n.chatListNewChat,
              onPressed: () => context.push('/new-chat'),
              child: const Icon(Icons.add_comment_outlined),
            ),
      appBar: AppBar(
        title: Text(_showArchived
            ? context.l10n.chatListArchived
            : switch (widget.mode) {
                ChatListMode.people => context.l10n.chatListAppTitlePeople,
                ChatListMode.bots => context.l10n.chatListAppTitleBots,
                ChatListMode.all => context.l10n.chatListAppTitle,
              }),
        leading: _showArchived
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() => _showArchived = false),
              )
            : null,
        actions: [
          // '비서' 탭에서는 비서 마켓(추가)으로 바로 들어가는 동선을 강조한다(IMP-26).
          if (!_showArchived && _filter == ChatListMode.bots)
            IconButton(
              tooltip: context.l10n.chatListBotAddMarket,
              icon: const Icon(Icons.add_business_outlined),
              onPressed: () => context.push('/assistants/market'),
            ),
          IconButton(
            tooltip: context.l10n.chatListBotDirectory,
            icon: const Icon(Icons.smart_toy_outlined),
            onPressed: () => context.push('/assistants'),
          ),
          if (widget.mode != ChatListMode.bots)
            IconButton(
              tooltip: context.l10n.chatListMyProfile,
              icon: const Icon(Icons.account_circle_outlined),
              onPressed: () => context.go('/profile'),
            ),
          IconButton(
            tooltip: context.l10n.chatListRecordsHub,
            icon: const Icon(Icons.folder_shared_outlined),
            onPressed: () => context.go('/records'),
          ),
        ],
      ),
      body: Column(
        children: [
          // 이메일 미인증 안내 배너 (보관함 모드에서는 숨김)
          if (!_showArchived) const EmailUnverifiedBanner(),
          // 사람/비서 분리 세그먼트 (보관함·고정 모드에서는 숨김)
          if (!_showArchived && !_fixedMode)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: SegmentedButton<ChatListMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: ChatListMode.all, label: Text(context.l10n.chatListFilterAll)),
                  ButtonSegment(
                      value: ChatListMode.people,
                      label: Text(context.l10n.chatListFilterPeople),
                      icon: const Icon(Icons.person_outline, size: 18)),
                  ButtonSegment(
                      value: ChatListMode.bots,
                      label: Text(context.l10n.chatListFilterBots),
                      icon: const Icon(Icons.smart_toy_outlined, size: 18)),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
            ),
          Expanded(
            child: conversations.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorRetry(
          message: context.l10n.chatListLoadFailed(e.toString()),
          onRetry: () => ref.invalidate(conversationsProvider),
        ),
        data: (list) {
          final archivedCount = list.where((c) => c.archived).length;
          bool matchesFilter(Conversation c) {
            if (_showArchived) return true; // 보관함은 필터 미적용
            switch (_filter) {
              case ChatListMode.all:
                return true;
              case ChatListMode.people:
                return !c.isBotDm;
              case ChatListMode.bots:
                return c.isBotDm;
            }
          }

          final visible = list
              .where((c) => (_showArchived ? c.archived : !c.archived) && matchesFilter(c))
              .toList()
            ..sort((a, b) {
              if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
              // '전체' 탭에서는 비서를 위로 모아 사람과 시각적으로 분리.
              // '사람'·'비서' 탭은 한 종류만 보이므로 이 분리가 무의미하다.
              if (_filter == ChatListMode.all && a.isBotDm != b.isBotDm) {
                return a.isBotDm ? -1 : 1;
              }
              final am = a.lastMessage?.id ?? '';
              final bm = b.lastMessage?.id ?? '';
              return bm.compareTo(am);
            });

          // 해당 분류에 대화가 없을 때 안내(보관함 진입 타일은 별도 유지).
          if (visible.isEmpty && !(_showArchived && archivedCount > 0)) {
            return RefreshIndicator(
              onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
              child: ListView(
                children: [
                  if (!_showArchived && archivedCount > 0)
                    ListTile(
                      leading: const Icon(Icons.archive_outlined),
                      title: Text(context.l10n.chatListArchivedCount(archivedCount)),
                      onTap: () => setState(() => _showArchived = true),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 80, 24, 16),
                    child: Center(child: Text(_emptyMessage(context), textAlign: TextAlign.center)),
                  ),
                  // 비서 탭 빈 상태: 비서 마켓 진입 CTA(IMP-26).
                  if (!_showArchived && _filter == ChatListMode.bots)
                    Center(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.storefront_outlined),
                        label: Text(context.l10n.chatListMarketBrowse),
                        onPressed: () => context.push('/assistants/market'),
                      ),
                    ),
                ],
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
            child: ListView.builder(
              itemCount: visible.length + ((!_showArchived && archivedCount > 0) ? 1 : 0),
              itemBuilder: (context, i) {
                if (!_showArchived && archivedCount > 0 && i == 0) {
                  return ListTile(
                    leading: const Icon(Icons.archive_outlined),
                    title: Text(context.l10n.chatListArchivedCount(archivedCount)),
                    onTap: () => setState(() => _showArchived = true),
                  );
                }
                final c = visible[i - ((!_showArchived && archivedCount > 0) ? 1 : 0)];
                final last = c.lastMessage;
                final scheme = Theme.of(context).colorScheme;
                // 제목 우선순위: dm은 상대 닉네임, bot_dm/그룹은 title 폴백.
                final avatarName = c.displayTitle ??
                    (c.isBotDm ? context.l10n.chatListBotName : context.l10n.chatListConversation);
                final titleText = c.displayTitle ??
                    (c.isBotDm ? context.l10n.chatListBotNameAi : context.l10n.chatListConversation);
                return ListTile(
                  selected: c.id == widget.selectedId,
                  leading: Avatar(
                      name: avatarName,
                      isBot: c.isBotDm,
                      avatarUrl: c.avatarUrl,
                      emoji: c.isBotDm ? c.botEmoji : null),
                  title: Row(children: [
                    Flexible(
                        child: Text(titleText,
                            overflow: TextOverflow.ellipsis)),
                    if (c.pinned)
                      Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Icon(Icons.push_pin, size: 13, color: scheme.onSurfaceVariant)),
                    if (c.muted)
                      Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Icon(Icons.notifications_off,
                              size: 13, color: scheme.onSurfaceVariant)),
                  ]),
                  subtitle: last == null
                      ? null
                      : Text(
                          _previewText(context, last),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: c.unreadCount > 0 && !c.muted
                      ? _UnreadBadge(count: c.unreadCount)
                      : null,
                  onTap: () => widget.onOpen(c),
                  onLongPress: () => _actions(c),
                );
              },
            ),
          );
        },
            ),
          ),
        ],
      ),
    );
  }
}

/// 카카오톡 스타일 빨간 원형 미읽음 배지(IMP-53). 테마 Badge 스타일과 무관하게
/// 항상 또렷하게 보이도록 명시적으로 그린다. 99 초과는 "99+"로 표기.
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final label = count > 99 ? '99+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: const BoxDecoration(
        color: Color(0xFFE53935), // 카카오톡 류 빨강
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}
