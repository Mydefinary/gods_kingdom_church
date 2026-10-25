import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/models/models.dart';
import '../../core/theme/krds_theme.dart';
import '../../core/widgets/avatar.dart';
import 'cards/card_registry.dart';
import 'chat_attachment.dart';
import 'chat_providers.dart';

const _reactionEmojis = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

String _hhmm(DateTime? dt) {
  if (dt == null) return '';
  final l = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}

String _dateLabel(BuildContext context, DateTime dt) {
  final l = dt.toLocal();
  final now = DateTime.now();
  final d = DateTime(l.year, l.month, l.day);
  final diff = DateTime(now.year, now.month, now.day).difference(d).inDays;
  if (diff == 0) return context.l10n.chatRoomToday;
  if (diff == 1) return context.l10n.chatRoomYesterday;
  // 날짜 구분선은 로케일에 맞춰 포맷(ko: 7월 12일 / en: July 12 / ja: 7月12日).
  // 로케일 심볼이 초기화 전이면(테스트 등) 숫자 포맷으로 안전 폴백.
  final locale = Localizations.localeOf(context).toString();
  try {
    final fmt = l.year == now.year
        ? DateFormat.MMMMd(locale)
        : DateFormat.yMMMMd(locale);
    return fmt.format(l);
  } catch (_) {
    return l.year == now.year
        ? '${l.month}/${l.day}'
        : '${l.year}/${l.month}/${l.day}';
  }
}

bool _sameDay(DateTime a, DateTime b) {
  final la = a.toLocal(), lb = b.toLocal();
  return la.year == lb.year && la.month == lb.month && la.day == lb.day;
}

class ChatRoomScreen extends ConsumerStatefulWidget {
  const ChatRoomScreen({super.key, required this.conversationId, this.title});

  final String conversationId;
  final String? title;

  @override
  ConsumerState<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends ConsumerState<ChatRoomScreen> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  StreamSubscription? _typingSub;
  Timer? _typingClear;
  Timer? _typingThrottle;
  String? _typingName;
  bool _didInitialScroll = false; // 방 진입 후 최초 1회 최신(맨 아래)로 점프했는지

  /// 활성 대화 추적 notifier를 initState에서 캡처해 둔다.
  /// dispose()에서 ref.read을 호출하면 위젯 teardown 중 예외가 날 수 있어(특히
  /// 위젯테스트 teardown), 안전하게 미리 잡아 둔 참조로만 clear한다.
  late final ActiveConversationNotifier _activeConv;

  /// 다음 프레임에 리스트를 맨 아래(최신 메시지)로 점프시킨다.
  /// [retry]=true면 가변 높이(이미지/카드) 항목이 늦게 레이아웃돼 maxScrollExtent가
  /// 늘어나는 경우를 대비해 한 프레임 더 기다렸다 다시 점프한다(진입 시 사용).
  void _jumpToBottom({bool retry = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      if (retry) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    // 활성 대화 notifier를 미리 캡처(dispose에서 ref 접근 회피).
    _activeConv = ref.read(activeConversationProvider.notifier);
    // 이 방을 보고 있는 동안엔 새 메시지에 로컬 알림을 띄우지 않는다(IMP-52).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _activeConv.set(widget.conversationId);
      }
    });
    final myId = ref.read(authProvider).userId;
    _typingSub = ref.read(wsClientProvider).events.listen((evt) {
      if (evt['type'] != 'typing') return;
      final p = (evt['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
      if (p['conversation_id'] != widget.conversationId) return;
      if (p['user_id'] == myId) return;
      if (!mounted) return;
      // '상대방'은 표시용이 아니라 내부 센티넬. build에서 l10n(chatRoomPartner)으로 치환해 노출한다.
      setState(() => _typingName = '상대방');
      _typingClear?.cancel();
      _typingClear = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _typingName = null);
      });
    });
  }

  @override
  void dispose() {
    // 활성 대화 추적 해제(다른 방이 이미 set했다면 건드리지 않음).
    // initState에서 캡처한 참조를 사용 — teardown 중 ref.read 예외 방지.
    _activeConv.clear(widget.conversationId);
    _typingSub?.cancel();
    _typingClear?.cancel();
    _typingThrottle?.cancel();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onInputChanged(String _) {
    if (_typingThrottle?.isActive ?? false) return;
    _typingThrottle = Timer(const Duration(seconds: 2), () {});
    ref.read(wsClientProvider).send('typing.start', {'conversation_id': widget.conversationId});
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final editing = ref.read(editingTargetProvider(widget.conversationId));
    final notifier = ref.read(chatRoomProvider(widget.conversationId).notifier);
    if (editing != null) {
      notifier.editMessage(editing.id, text);
      ref.read(editingTargetProvider(widget.conversationId).notifier).clear();
    } else {
      final reply = ref.read(replyTargetProvider(widget.conversationId));
      notifier.sendText(text, replyTo: reply?.id);
      ref.read(replyTargetProvider(widget.conversationId).notifier).clear();
    }
    _input.clear();
  }

  /// 데스크톱/웹 여부. 여기서만 Enter=전송(모바일은 Enter=줄바꿈).
  /// dart:io Platform은 웹에서 못 쓰므로 foundation의 defaultTargetPlatform 사용.
  bool get _isDesktopOrWeb =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// 입력창 하드웨어 키 처리(데스크톱/웹 전용):
  /// - Enter = 전송, Shift+Enter = 줄바꿈(통과).
  /// - 모바일은 가로채지 않아 Enter가 순수 줄바꿈이 된다.
  KeyEventResult _handleInputKey(FocusNode node, KeyEvent event) {
    if (!_isDesktopOrWeb) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k != LogicalKeyboardKey.enter && k != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    // Shift+Enter는 줄바꿈으로 통과.
    if (HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
    // IME 조합 중(한글 입력 확정) 엔터는 전송이 아니라 조합 확정으로 넘긴다.
    // (웹에서 조합 확정 엔터가 전송으로 새는 것 방지)
    if (_input.value.composing.isValid) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  /// 비서 DM 입력창 힌트: 비서 종류(assistantKey)에 맞춘 안내. 봇 DM이 아니면 null.
  String? _botHint(BuildContext context) {
    if (!_isBotDm) return null;
    switch (_conv?.assistantKey) {
      case 'schedule':
        return context.l10n.chatRoomBotHintSchedule;
      case 'summary':
        return context.l10n.chatRoomBotHintSummary;
      case 'family':
        return context.l10n.chatRoomBotHintFamily;
      case 'health':
        return context.l10n.chatRoomBotHintHealth;
      case 'vehicle':
        return context.l10n.chatRoomBotHintVehicle;
      case 'main':
      default:
        return context.l10n.chatRoomBotHintMain;
    }
  }

  /// 첨부 업로드 성공 → 사진 메시지로 전송(답장 컨텍스트 유지). 기존 send 흐름 재사용.
  /// 1장이면 image, 2장 이상이면 album으로 전송한다(sendAlbum이 분기).
  void _onImageUploaded(List<String> attachmentIds) {
    if (attachmentIds.isEmpty) return;
    final reply = ref.read(replyTargetProvider(widget.conversationId));
    ref
        .read(chatRoomProvider(widget.conversationId).notifier)
        .sendAlbum(attachmentIds, replyTo: reply?.id);
    ref.read(replyTargetProvider(widget.conversationId).notifier).clear();
  }

  void _onCardAction(Message message, CardAction action) {
    if (action.kind == 'quick_reply') {
      ref.read(chatRoomProvider(widget.conversationId).notifier).sendText(
            action.label,
            replyTo: message.id,
            actionId: action.actionId,
          );
      return;
    }
    if (action.kind == 'deeplink' && (action.uri ?? '').startsWith('sebastian://records')) {
      context.go('/records');
    }
  }

  Conversation? get _conv => ref.watch(conversationsProvider).value?.cast<Conversation?>().firstWhere(
        (c) => c?.id == widget.conversationId,
        orElse: () => null,
      );

  bool get _isGroup => _conv?.type == 'group';
  bool get _isBotDm => _conv?.isBotDm ?? false;

  /// AppBar 제목: 그룹은 텍스트, 1:1/비서 DM은 아바타+닉네임(비서는 AI 뱃지).
  ///
  /// 비서 이름은 사용자가 커스터마이즈하면 서버가 bot_dm Conversation.title을
  /// 갱신한다(effective_name). 따라서 라우터로 받은 정적 widget.title보다
  /// 실시간 목록의 conv.title을 우선해 "수정된 비서 이름"이 항상 반영되게 한다.
  Widget _buildAppBarTitle(BuildContext context) {
    final conv = _conv;
    // dm은 상대 닉네임 우선, bot_dm/그룹은 대화 title 폴백.
    final titleText = conv?.displayTitle ??
        widget.title ??
        (_isBotDm ? context.l10n.chatRoomAssistant : context.l10n.chatRoomConversation);
    if (_isGroup || conv == null) {
      return Text(titleText);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Avatar(
            name: titleText,
            isBot: _isBotDm,
            avatarUrl: conv.avatarUrl,
            emoji: _isBotDm ? conv.botEmoji : null,
            radius: 16),
        const SizedBox(width: 8),
        Flexible(child: Text(titleText, overflow: TextOverflow.ellipsis)),
        if (_isBotDm) ...[
          const SizedBox(width: 6),
          const _AiBadge(),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(chatRoomProvider(widget.conversationId));
    final botStatus = ref.watch(botStatusProvider(widget.conversationId)).value;
    final myId = ref.watch(authProvider).userId;
    final reply = ref.watch(replyTargetProvider(widget.conversationId));
    final editing = ref.watch(editingTargetProvider(widget.conversationId));
    // build 초입 1회 계산 후 재사용(_conv 게터의 반복 watch 회피).
    final conv = _conv;
    final pinned = conv?.pinnedMessage;
    // 비서 DM이면 봇 발신자 표시명을 (커스텀이 반영된) 대화 제목으로 통일.
    // 봇 메시지 sender.nickname은 공유 봇 User의 기본 닉네임이라 커스텀 이름이 안 담긴다.
    final assistantName =
        (conv?.isBotDm ?? false) ? (conv?.title ?? widget.title) : null;

    ref.listen(chatRoomProvider(widget.conversationId), (_, next) {
      // 새 메시지 수신/전송 시, 사용자가 바닥 근처를 보고 있을 때만 하단 고정.
      // (과거 메시지를 읽는 중이면 강제 점프하지 않는다.)
      if (_scroll.hasClients) {
        final pos = _scroll.position;
        if (pos.maxScrollExtent - pos.pixels < 200) {
          _jumpToBottom();
        }
      } else {
        _jumpToBottom();
      }
      // 방을 보는 동안 최신 메시지를 읽음 처리(상대에게 read.update 전파 + 내 미읽음 해제)
      final list = next.value;
      if (list != null && list.isNotEmpty && !list.last.pending) {
        ref.read(wsClientProvider).markRead(widget.conversationId, list.last.id);
      }
    });

    // '상대방' 센티넬은 표시 시점에 l10n(chatRoomPartner)으로 치환한다.
    final typingDisplay =
        _typingName == '상대방' ? context.l10n.chatRoomPartner : _typingName;
    final statusText = botStatus != null
        ? context.l10n.chatRoomAssistantThinking(assistantName ?? context.l10n.chatRoomAssistant)
        : (typingDisplay != null ? context.l10n.chatRoomTyping(typingDisplay) : null);

    return Scaffold(
      appBar: AppBar(
        title: _buildAppBarTitle(context),
        actions: [
          if (_isGroup)
            IconButton(
              tooltip: context.l10n.chatRoomMembers,
              icon: const Icon(Icons.group_outlined),
              onPressed: () => context.push(
                  '/chat/${widget.conversationId}/members',
                  extra: widget.title),
            ),
          IconButton(
            tooltip: context.l10n.chatRoomNotes,
            icon: const Icon(Icons.sticky_note_2_outlined),
            onPressed: () => context.push(
                '/chat/${widget.conversationId}/notes',
                extra: widget.title),
          ),
          IconButton(
            tooltip: context.l10n.chatRoomSearch,
            icon: const Icon(Icons.search),
            onPressed: () => context.push(
                '/chat/${widget.conversationId}/search',
                extra: widget.title),
          ),
        ],
      ),
      body: Column(
        children: [
          if (pinned != null) _PinnedBanner(conversationId: widget.conversationId, message: pinned),
          Expanded(
            child: messages.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text(context.l10n.chatRoomLoadFailed(e.toString()))),
              data: (list) {
                // 방 진입 후 최초로 메시지가 그려지는 프레임에 맨 아래(최신)로 점프.
                // ref.listen은 최초 로드(첫 데이터)에는 발동하지 않으므로 여기서 처리한다.
                if (!_didInitialScroll && list.isNotEmpty) {
                  _didInitialScroll = true;
                  _jumpToBottom(retry: true);
                }
                return ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final m = list[i];
                  final prev = i > 0 ? list[i - 1] : null;
                  final showDate = m.createdAt != null &&
                      (prev?.createdAt == null || !_sameDay(prev!.createdAt!, m.createdAt!));
                  return Column(
                    children: [
                      if (showDate) _DateDivider(label: _dateLabel(context, m.createdAt!)),
                      _Bubble(
                        message: m,
                        mine: m.sender.id == myId,
                        conversationId: widget.conversationId,
                        assistantName: assistantName,
                        onAction: (a) => _onCardAction(m, a),
                        isLastMine: m.sender.id == myId &&
                            list.skip(i + 1).every((x) => x.sender.id != myId),
                      ),
                    ],
                  );
                },
              );
              },
            ),
          ),
          if (statusText != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(children: [
                const SizedBox(
                    width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Text(statusText, style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          if (editing != null)
            _ComposeContextBar(
              label: context.l10n.chatRoomEditing,
              text: editing.text,
              onInit: () => _input.text = editing.text,
              onClose: () {
                ref.read(editingTargetProvider(widget.conversationId).notifier).clear();
                _input.clear();
              },
            )
          else if (reply != null)
            _ComposeContextBar(
              label: context.l10n.chatRoomReplyTo(reply.sender.nickname),
              text: reply.deleted ? context.l10n.chatRoomDeletedMessage : reply.text,
              onClose: () =>
                  ref.read(replyTargetProvider(widget.conversationId).notifier).clear(),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Row(
                children: [
                  ChatAttachButton(onUploaded: _onImageUploaded),
                  Expanded(
                    // 데스크톱/웹에서만 Enter=전송으로 가로챈다(모바일은 Enter=줄바꿈).
                    // canRequestFocus:false — 포커스는 안 받고 자식 키 이벤트만 관찰.
                    child: Focus(
                      canRequestFocus: false,
                      onKeyEvent: _handleInputKey,
                      child: TextField(
                        controller: _input,
                        focusNode: _inputFocus,
                        minLines: 1,
                        maxLines: 5,
                        onChanged: _onInputChanged,
                        decoration: InputDecoration(
                          // 일반 채팅은 힌트를 비워 깔끔하게.
                          // 비서 DM은 비서 종류에 맞춘 안내를 짧게 노출.
                          hintText: _botHint(context),
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        // 엔터=줄바꿈(모바일). 데스크톱/웹 Enter 전송은 위 Focus가 처리.
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _send,
                    icon: const Icon(Icons.send),
                    // 터치 타겟 44px+ 보장.
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateDivider extends StatelessWidget {
  const _DateDivider({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
          child: Text(label, style: Theme.of(context).textTheme.labelSmall),
        ),
      ),
    );
  }
}

/// 비서(AI) 식별용 작은 뱃지. 사람과 시각적으로 구분.
class _AiBadge extends StatelessWidget {
  const _AiBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text('AI',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onTertiaryContainer,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                height: 1.1,
              )),
    );
  }
}

class _PinnedBanner extends ConsumerWidget {
  const _PinnedBanner({required this.conversationId, required this.message});
  final String conversationId;
  final Message message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: ListTile(
        dense: true,
        leading: Icon(Icons.push_pin, size: 18, color: scheme.primary),
        title: Text(context.l10n.chatRoomPinnedMessage, style: Theme.of(context).textTheme.labelSmall),
        subtitle: Text(message.deleted ? context.l10n.chatRoomDeletedMessage : message.text,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: IconButton(
          icon: const Icon(Icons.close, size: 18),
          onPressed: () => ref.read(chatRoomProvider(conversationId).notifier).unpin(),
        ),
      ),
    );
  }
}

class _ComposeContextBar extends StatefulWidget {
  const _ComposeContextBar(
      {required this.label, required this.text, required this.onClose, this.onInit});
  final String label;
  final String text;
  final VoidCallback onClose;
  final VoidCallback? onInit;

  @override
  State<_ComposeContextBar> createState() => _ComposeContextBarState();
}

class _ComposeContextBarState extends State<_ComposeContextBar> {
  @override
  void initState() {
    super.initState();
    if (widget.onInit != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onInit!());
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Row(children: [
        Container(width: 3, height: 32, color: scheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary)),
              Text(widget.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        IconButton(icon: const Icon(Icons.close, size: 18), onPressed: widget.onClose),
      ]),
    );
  }
}

class _Bubble extends ConsumerWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.conversationId,
    required this.onAction,
    this.assistantName,
    this.isLastMine = false,
  });

  final Message message;
  final bool mine;
  final String conversationId;
  final void Function(CardAction) onAction;
  final String? assistantName; // 비서 DM에서 봇 발신자에 쓸 커스텀 표시명(없으면 sender.nickname)
  final bool isLastMine; // 내 최신 메시지에만 읽음 표식 표시(중복 방지)

  /// 발신자 표시명: 봇이고 커스텀 비서명이 있으면 그걸로, 아니면 원래 닉네임.
  String get _senderName =>
      (message.sender.isBot && (assistantName?.isNotEmpty ?? false))
          ? assistantName!
          : message.sender.nickname;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final myId = ref.watch(authProvider).userId;
    final isCard = message.contentType == 'card' && message.card != null;
    final isImage = message.contentType == 'image';
    final isAlbum = message.contentType == 'album';

    final dark = Theme.of(context).brightness == Brightness.dark;
    // 사람/봇/나 3종 색 구분(채팅 전용 토큰 — 다른 화면 회귀 0). 라이트/다크 둘 다 대비 확보.
    final bubbleColor = mine
        ? (dark ? Krds.chatBubbleMineDark : Krds.chatBubbleMine)
        : message.sender.isBot
            ? (dark ? Krds.chatBubbleBotDark : Krds.chatBubbleBot)
            : (dark ? Krds.chatBubblePeerDark : Krds.chatBubblePeer);
    // 비대칭 라운드(8px 기본, 말하는 쪽 모서리만 작게). 내 메시지는 우하단, 상대는 좌상단.
    const r = Radius.circular(8);
    const rTip = Radius.circular(3);
    final bubbleRadius = mine
        ? const BorderRadius.only(
            topLeft: r, topRight: r, bottomLeft: r, bottomRight: rTip)
        : const BorderRadius.only(
            topLeft: rTip, topRight: r, bottomLeft: r, bottomRight: r);

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bubbleColor,
        borderRadius: bubbleRadius,
        // 그림자 대신 은은한 1px 보더로 톤 분리(라이트만; 다크는 색만으로 충분).
        border: dark ? null : Border.all(color: Krds.chatBubbleBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(_senderName,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: scheme.onSurfaceVariant)),
                ),
                if (message.sender.isBot) ...[
                  const SizedBox(width: 4),
                  const _AiBadge(),
                ],
              ]),
            ),
          if (message.forwardedFrom != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(context.l10n.chatRoomForwardedFrom(message.forwardedFrom!),
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: scheme.primary, fontStyle: FontStyle.italic)),
            ),
          if (message.replyPreview != null) _QuotedPreview(preview: message.replyPreview!),
          if (message.deleted)
            Text(context.l10n.chatRoomDeletedMessage,
                style: TextStyle(fontStyle: FontStyle.italic, color: scheme.onSurfaceVariant))
          else ...[
            if (isImage)
              ChatImageAttachment(
                  attachmentId: message.attachmentId, pending: message.pending),
            if (isAlbum)
              ChatAlbumAttachment(
                  attachmentIds: message.attachmentIds ?? const [],
                  pending: message.pending),
            if (message.text.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: (isImage || isAlbum) ? 6 : 0),
                child: SelectableText(message.text,
                    contextMenuBuilder: (ctx, st) => _menu(ctx, ref, st)),
              ),
            if (isCard)
              Padding(
                padding: EdgeInsets.only(top: message.text.isNotEmpty ? 8 : 0),
                child: CardRegistry.build(context, message.card!, onAction),
              ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (message.edited && !message.deleted)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(context.l10n.chatRoomEdited,
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: scheme.onSurfaceVariant, fontSize: 10)),
                ),
              if (message.pending)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(Icons.schedule, size: 11, color: scheme.onSurfaceVariant),
                ),
              Text(_hhmm(message.createdAt),
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant, fontSize: 10)),
            ]),
          ),
        ],
      ),
    );

    final bubbleWithGesture = message.deleted
        ? bubble
        : GestureDetector(
            onLongPress: () => _showActions(context, ref), // 모바일: 길게 누르기
            onSecondaryTap: () => _showActions(context, ref), // PC: 우클릭
            child: bubble,
          );

    final row = Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!mine) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Avatar(name: _senderName, isBot: message.sender.isBot, radius: 18),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(child: bubbleWithGesture),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          row,
          if (mine && isLastMine && !message.pending && !message.deleted)
            Builder(builder: (context) {
              final receipt = ref.watch(readReceiptProvider(conversationId));
              final read = receipt != null && receipt.compareTo(message.id) >= 0;
              if (!read) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 2, right: 2),
                child: Text(context.l10n.chatRoomRead,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: scheme.primary, fontSize: 10)),
              );
            }),
          if (message.reactions.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 2, left: mine ? 0 : 44),
              child: Wrap(
                spacing: 4,
                children: [
                  for (final r in message.reactions)
                    GestureDetector(
                      onTap: () => ref
                          .read(chatRoomProvider(conversationId).notifier)
                          .toggleReaction(message.id, r.emoji),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: r.mine(myId)
                              ? scheme.primaryContainer
                              : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                          border:
                              r.mine(myId) ? Border.all(color: scheme.primary, width: 1) : null,
                        ),
                        child: Text('${r.emoji} ${r.count}', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _menu(BuildContext context, WidgetRef ref, EditableTextState st) {
    final items = [...st.contextMenuButtonItems];
    void add(String label, VoidCallback fn) =>
        items.add(ContextMenuButtonItem(label: label, onPressed: () {
          st.hideToolbar();
          fn();
        }));
    add(context.l10n.chatRoomActionReply, () => ref.read(replyTargetProvider(conversationId).notifier).set(message));
    add(context.l10n.chatRoomActionReact, () => _showReactionPicker(context, ref));
    add(context.l10n.chatRoomActionForward, () => _showForwardPicker(context, ref));
    add(context.l10n.chatRoomActionPin, () => ref.read(chatRoomProvider(conversationId).notifier).pinMessage(message.id));
    if (mine) {
      add(context.l10n.chatRoomActionEdit, () => ref.read(editingTargetProvider(conversationId).notifier).set(message));
      add(context.l10n.commonDelete, () => ref.read(chatRoomProvider(conversationId).notifier).deleteMessage(message.id));
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
        anchors: st.contextMenuAnchors, buttonItems: items);
  }

  void _showActions(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _tile(context, Icons.reply, context.l10n.chatRoomActionReply,
              () => ref.read(replyTargetProvider(conversationId).notifier).set(message)),
          _tile(context, Icons.add_reaction_outlined, context.l10n.chatRoomActionReact,
              () => _showReactionPicker(context, ref)),
          _tile(context, Icons.forward, context.l10n.chatRoomActionForward, () => _showForwardPicker(context, ref)),
          _tile(context, Icons.push_pin_outlined, context.l10n.chatRoomActionPin,
              () => ref.read(chatRoomProvider(conversationId).notifier).pinMessage(message.id)),
          if (message.text.isNotEmpty)
            _tile(context, Icons.copy, context.l10n.chatRoomActionCopy, () => _copy(context, message.text)),
          if (mine)
            _tile(context, Icons.edit_outlined, context.l10n.chatRoomActionEdit,
                () => ref.read(editingTargetProvider(conversationId).notifier).set(message)),
          if (mine)
            _tile(context, Icons.delete_outline, context.l10n.commonDelete,
                () => ref.read(chatRoomProvider(conversationId).notifier).deleteMessage(message.id)),
        ]),
      ),
    );
  }

  ListTile _tile(BuildContext context, IconData icon, String label, VoidCallback fn) => ListTile(
        leading: Icon(icon),
        title: Text(label),
        onTap: () {
          Navigator.pop(context);
          fn();
        },
      );

  void _showReactionPicker(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(alignment: WrapAlignment.spaceAround, children: [
            for (final e in _reactionEmojis)
              IconButton(
                icon: Text(e, style: const TextStyle(fontSize: 26)),
                onPressed: () {
                  Navigator.pop(context);
                  ref.read(chatRoomProvider(conversationId).notifier).toggleReaction(message.id, e);
                },
              ),
          ]),
        ),
      ),
    );
  }

  void _showForwardPicker(BuildContext context, WidgetRef ref) {
    final convs = ref.read(conversationsProvider).value ?? [];
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(context.l10n.chatRoomForwardPick, style: Theme.of(context).textTheme.titleSmall),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in convs)
                  ListTile(
                    leading: Avatar(name: c.title ?? context.l10n.chatRoomConversation, isBot: c.isBotDm, radius: 16),
                    title: Text(c.title ?? (c.isBotDm ? context.l10n.chatRoomAssistant : context.l10n.chatRoomConversation)),
                    onTap: () {
                      Navigator.pop(context);
                      ref
                          .read(chatRoomProvider(conversationId).notifier)
                          .forwardMessage(message.id, c.id);
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(context.l10n.chatRoomForwarded), duration: const Duration(seconds: 1)));
                    },
                  ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

void _copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.chatRoomCopied), duration: const Duration(seconds: 1)));
  }
}

class _QuotedPreview extends StatelessWidget {
  const _QuotedPreview({required this.preview});
  final ReplyPreview preview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: scheme.primary, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(preview.nickname,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.primary)),
          Text(preview.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
