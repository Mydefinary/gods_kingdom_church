/// docs/protocol.md 계약의 클라이언트측 모델.
class Sender {
  final String id;
  final String kind; // user | bot
  final String nickname;

  const Sender({required this.id, required this.kind, required this.nickname});

  bool get isBot => kind == 'bot';

  factory Sender.fromJson(Map<String, dynamic> j) => Sender(
        id: j['id'] as String,
        kind: j['kind'] as String? ?? 'user',
        nickname: j['nickname'] as String? ?? '',
      );
}

class CardAction {
  final String actionId;
  final String label;
  final String kind; // deeplink | quick_reply
  final String? uri;

  const CardAction(
      {required this.actionId, required this.label, required this.kind, this.uri});

  factory CardAction.fromJson(Map<String, dynamic> j) => CardAction(
        actionId: j['action_id'] as String? ?? '',
        label: j['label'] as String? ?? '',
        kind: j['kind'] as String? ?? 'quick_reply',
        uri: j['uri'] as String?,
      );
}

class BotCard {
  final String cardType;
  final String fallbackText;
  final String? title;
  final String? body;
  final String? sourceUrl;
  final List<({String label, String value})> rows;
  final List<CardAction> actions;
  final Map<String, dynamic> raw;

  const BotCard({
    required this.cardType,
    required this.fallbackText,
    this.title,
    this.body,
    this.sourceUrl,
    this.rows = const [],
    this.actions = const [],
    this.raw = const {},
  });

  factory BotCard.fromJson(Map<String, dynamic> j) => BotCard(
        cardType: j['card_type'] as String? ?? 'unknown',
        fallbackText: j['fallback_text'] as String? ?? '',
        title: j['title'] as String?,
        body: j['body'] as String?,
        sourceUrl: j['source_url'] as String?,
        rows: [
          for (final r in (j['rows'] as List? ?? const []))
            (label: r['label'] as String? ?? '', value: r['value'] as String? ?? '')
        ],
        actions: [
          for (final a in (j['actions'] as List? ?? const []))
            CardAction.fromJson(a as Map<String, dynamic>)
        ],
        raw: j,
      );
}

class Reaction {
  final String emoji;
  final List<String> userIds;
  const Reaction({required this.emoji, required this.userIds});

  int get count => userIds.length;
  bool mine(String? myId) => myId != null && userIds.contains(myId);

  factory Reaction.fromJson(Map<String, dynamic> j) => Reaction(
        emoji: j['emoji'] as String? ?? '',
        userIds: [for (final u in (j['user_ids'] as List? ?? const [])) u as String],
      );
}

class ReplyPreview {
  final String nickname;
  final String text;
  const ReplyPreview({required this.nickname, required this.text});

  factory ReplyPreview.fromJson(Map<String, dynamic> j) => ReplyPreview(
        nickname: j['nickname'] as String? ?? '',
        text: j['text'] as String? ?? '',
      );
}

class Message {
  final String id;
  final String conversationId;
  final Sender sender;
  final Map<String, dynamic> content;
  final String? replyTo;
  final ReplyPreview? replyPreview;
  final List<Reaction> reactions;
  final bool deleted;
  final bool edited;
  final DateTime? createdAt;
  final bool pending; // 낙관적 전송 중

  const Message({
    required this.id,
    required this.conversationId,
    required this.sender,
    required this.content,
    this.replyTo,
    this.replyPreview,
    this.reactions = const [],
    this.deleted = false,
    this.edited = false,
    this.createdAt,
    this.pending = false,
  });

  String get contentType => content['type'] as String? ?? 'text';
  String get text => content['text'] as String? ?? '';
  String? get attachmentId => content['attachment_id'] as String?;

  /// 앨범(다중 사진) 메시지의 attachment id 목록. content['attachment_ids'].
  List<String>? get attachmentIds {
    final ids = content['attachment_ids'];
    if (ids is List) return [for (final e in ids) e.toString()];
    return null;
  }
  String? get forwardedFrom => content['forwarded_from'] as String?;
  BotCard? get card => content['card'] is Map<String, dynamic>
      ? BotCard.fromJson(content['card'] as Map<String, dynamic>)
      : null;

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: j['message_id'] as String,
        conversationId: j['conversation_id'] as String,
        sender: Sender.fromJson(j['sender'] as Map<String, dynamic>),
        content: (j['content'] as Map?)?.cast<String, dynamic>() ?? const {},
        replyTo: j['reply_to'] as String?,
        replyPreview: j['reply_preview'] is Map<String, dynamic>
            ? ReplyPreview.fromJson(j['reply_preview'] as Map<String, dynamic>)
            : null,
        reactions: [
          for (final r in (j['reactions'] as List? ?? const []))
            Reaction.fromJson((r as Map).cast<String, dynamic>())
        ],
        deleted: j['deleted'] as bool? ?? false,
        edited: j['edited'] as bool? ?? false,
        createdAt: j['created_at'] != null
            ? DateTime.tryParse(j['created_at'] as String)
            : null,
      );

  Message copyWith({
    String? id,
    bool? pending,
    Map<String, dynamic>? content,
    List<Reaction>? reactions,
    bool? deleted,
    bool? edited,
  }) =>
      Message(
        id: id ?? this.id,
        conversationId: conversationId,
        sender: sender,
        content: content ?? this.content,
        replyTo: replyTo,
        replyPreview: replyPreview,
        reactions: reactions ?? this.reactions,
        deleted: deleted ?? this.deleted,
        edited: edited ?? this.edited,
        createdAt: createdAt,
        pending: pending ?? this.pending,
      );
}

class Conversation {
  final String id;
  final String type; // dm | group | bot_dm
  final String? title;
  final String? avatarUrl; // 표시용 사진 경로(있을 때만). bot_dm: 등록한 비서 사진. dm: 상대 사진(서버가 top-level로 세팅).
  final Message? lastMessage;
  final int unreadCount;
  final bool muted;
  final bool pinned;
  final bool archived;
  final Message? pinnedMessage;

  /// DM 상대 식별 (서버 `peer` 맵). 1:1 대화 제목/아바타에 사용.
  final String? peerUserId;
  final String? peerNickname;
  final String? peerAvatarUrl;

  /// bot_dm 비서 이모지(서버 top-level `emoji`). 사진이 없을 때 아바타 폴백으로 사용.
  final String? botEmoji;

  /// bot_dm 비서 종류(서버 top-level `assistant_key`). 입력창 힌트를 비서별로 고르는 데 사용.
  final String? assistantKey;

  const Conversation({
    required this.id,
    required this.type,
    this.title,
    this.avatarUrl,
    this.lastMessage,
    this.unreadCount = 0,
    this.muted = false,
    this.pinned = false,
    this.archived = false,
    this.pinnedMessage,
    this.peerUserId,
    this.peerNickname,
    this.peerAvatarUrl,
    this.botEmoji,
    this.assistantKey,
  });

  bool get isBotDm => type == 'bot_dm';
  bool get isDm => type == 'dm';

  /// 표시 제목: bot_dm은 비서명(title 폴백), dm은 상대 닉네임 우선, 그 외 title.
  /// 호출부에서 l10n 폴백을 마지막에 적용한다.
  String? get displayTitle => isDm ? (peerNickname ?? title) : title;

  factory Conversation.fromJson(Map<String, dynamic> j) {
    final peer = (j['peer'] as Map?)?.cast<String, dynamic>();
    return Conversation(
      id: j['id'] as String,
      type: j['type'] as String,
      title: j['title'] as String?,
      avatarUrl: j['avatar_url'] as String?,
      lastMessage: j['last_message'] != null
          ? Message.fromJson(j['last_message'] as Map<String, dynamic>)
          : null,
      unreadCount: j['unread_count'] as int? ?? 0,
      muted: j['muted'] as bool? ?? false,
      pinned: j['pinned'] as bool? ?? false,
      archived: j['archived'] as bool? ?? false,
      pinnedMessage: j['pinned_message'] is Map<String, dynamic>
          ? Message.fromJson(j['pinned_message'] as Map<String, dynamic>)
          : null,
      peerUserId: peer?['user_id'] as String?,
      peerNickname: peer?['nickname'] as String?,
      peerAvatarUrl: peer?['avatar_url'] as String?,
      botEmoji: j['emoji'] as String?,
      assistantKey: j['assistant_key'] as String?,
    );
  }
}
