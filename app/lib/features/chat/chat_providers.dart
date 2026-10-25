import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/models/models.dart';
import '../../core/notifications/local_notifications.dart';

const _uuid = Uuid();

/// 현재 열려 있는 대화 ID. 채팅방이 화면에 떠 있으면 해당 방의 새 메시지는
/// 로컬 알림을 띄우지 않는다(이미 보고 있으므로). 방을 닫으면 null로 복귀.
final activeConversationProvider =
    NotifierProvider<ActiveConversationNotifier, String?>(
        ActiveConversationNotifier.new);

class ActiveConversationNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? id) => state = id;
  void clear(String id) {
    if (state == id) state = null;
  }
}

/// 대화 목록: REST 로딩 + WS message.new 수신 시 갱신.
final conversationsProvider =
    AsyncNotifierProvider<ConversationsNotifier, List<Conversation>>(
        ConversationsNotifier.new);

class ConversationsNotifier extends AsyncNotifier<List<Conversation>> {
  StreamSubscription? _sub;

  @override
  Future<List<Conversation>> build() async {
    _sub?.cancel();
    _sub = ref.watch(wsClientProvider).events.listen((evt) {
      const triggers = {
        'message.new',
        'read.update',
        'conversation.pinned',
        'message.deleted',
        'user.updated', // 비서 사진/설정 변경 시 목록 아바타·제목 갱신
      };
      if (triggers.contains(evt['type'])) refresh();
      if (evt['type'] == 'message.new') {
        _maybeNotify(evt);
      }
    });
    ref.onDispose(() => _sub?.cancel());
    return _fetch();
  }

  /// 수신 메시지(내가 보낸 게 아닌)에 대해 진동 + (필요 시) 로컬 알림.
  /// - 내 메시지 / 음소거된 대화는 건너뜀.
  /// - 현재 보고 있는 대화이면 알림은 생략(진동만).
  /// WS 핸들러를 절대 죽이지 않도록 전체를 try/catch로 감싼다.
  void _maybeNotify(Map<String, dynamic> evt) {
    try {
      final payload =
          (evt['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
      final convId = payload['conversation_id'] as String?;
      if (convId == null) return;
      final sender = (payload['sender'] as Map?)?.cast<String, dynamic>();
      final senderId = sender?['id'] as String?;
      final myId = ref.read(authProvider).userId;
      // 내 메시지면 건너뜀.
      if (senderId != null && myId != null && senderId == myId) return;

      // 음소거된 대화면 건너뜀.
      final convs = state.value;
      Conversation? conv;
      if (convs != null) {
        for (final c in convs) {
          if (c.id == convId) {
            conv = c;
            break;
          }
        }
      }
      if (conv?.muted == true) return;

      // 수신 메시지: 항상 진동.
      try {
        HapticFeedback.vibrate();
      } catch (_) {}

      // 현재 보고 있는 대화이면 알림 생략.
      final active = ref.read(activeConversationProvider);
      if (active == convId) return;

      // 미리보기 텍스트/표시명 구성.
      final content =
          (payload['content'] as Map?)?.cast<String, dynamic>() ?? const {};
      final type = content['type'] as String? ?? 'text';
      String body = content['text'] as String? ?? '';
      if (body.isEmpty) {
        if (type == 'image') {
          body = '📷';
        } else if (type == 'album') {
          final ids = content['attachment_ids'];
          final n = ids is List ? ids.length : 0;
          body = '📷 사진 $n장';
        } else if (type == 'card') {
          body = (content['card'] as Map?)?['fallback_text'] as String? ?? '';
        }
      }
      final title = conv?.displayTitle ??
          (sender?['nickname'] as String?) ??
          (conv?.isBotDm == true ? '비서' : '새 메시지');

      // web/desktop은 LocalNotifications가 no-op.
      if (!kIsWeb) {
        ref.read(localNotificationsProvider).show(title: title, body: body);
      }
    } catch (_) {
      // 알림 실패가 목록 갱신/WS를 막지 않도록 무시.
    }
  }

  Future<List<Conversation>> _fetch() async {
    final api = ref.read(apiClientProvider);
    final res = await api.get('/conversations');
    return [
      for (final c in res['conversations'] as List)
        Conversation.fromJson(c as Map<String, dynamic>)
    ];
  }

  Future<void> refresh() async {
    state = AsyncData(await _fetch());
  }

  /// 대화별 음소거/고정/보관 토글 — PATCH 후 새로고침.
  Future<void> setState_(String conversationId,
      {bool? muted, bool? pinned, bool? archived}) async {
    final body = <String, dynamic>{};
    if (muted != null) body['muted'] = muted;
    if (pinned != null) body['pinned'] = pinned;
    if (archived != null) body['archived'] = archived;
    try {
      await ref.read(apiClientProvider).patch('/conversations/$conversationId/state', body);
    } catch (_) {}
    await refresh();
  }
}

/// 채팅방 하나의 메시지 타임라인 (낙관적 전송 + WS 실시간 병합).
final chatRoomProvider = AsyncNotifierProvider.family<ChatRoomNotifier,
    List<Message>, String>(ChatRoomNotifier.new);

class ChatRoomNotifier extends AsyncNotifier<List<Message>> {
  ChatRoomNotifier(this.conversationId);

  final String conversationId;
  StreamSubscription? _sub;

  @override
  Future<List<Message>> build() async {
    _sub?.cancel();
    _sub = ref.watch(wsClientProvider).events.listen(_onEvent);
    ref.onDispose(() => _sub?.cancel());
    final api = ref.read(apiClientProvider);
    final res = await api.get('/conversations/$conversationId/messages');
    final msgs = [
      for (final m in res['messages'] as List)
        Message.fromJson(m as Map<String, dynamic>)
    ];
    return msgs.reversed.toList(); // 서버는 최신순 → 화면은 오래된 순
  }

  void _onEvent(Map<String, dynamic> evt) {
    final type = evt['type'] as String? ?? '';
    final payload = (evt['payload'] as Map?)?.cast<String, dynamic>() ?? const {};

    if (type == 'message.new' && payload['conversation_id'] == conversationId) {
      final msg = Message.fromJson(payload);
      final current = [...?state.value];
      // 이미 서버 ID로 존재하면 중복 — 무시
      if (current.any((m) => m.id == msg.id)) return;
      // 내가 보낸 메시지의 에코: 낙관적 버블(id == client_msg_id)을 확정본으로 교체.
      // (message.new가 message.ack보다 먼저 도착해도 중복이 생기지 않도록)
      final clientMsgId = payload['client_msg_id'] as String?;
      if (clientMsgId != null) {
        final idx = current.indexWhere((m) => m.id == clientMsgId);
        if (idx >= 0) {
          current[idx] = msg;
          state = AsyncData(current);
          return;
        }
      }
      state = AsyncData([...current, msg]);
      // 보고 있는 방이므로 즉시 읽음 처리
      ref.read(wsClientProvider).markRead(conversationId, msg.id);
      return;
    }

    if (type == 'message.deleted' && payload['conversation_id'] == conversationId) {
      final mid = payload['message_id'] as String?;
      if (mid == null) return;
      final current = [...?state.value];
      final idx = current.indexWhere((m) => m.id == mid);
      if (idx >= 0) {
        current[idx] = current[idx].copyWith(deleted: true, content: {'type': 'deleted'});
        state = AsyncData(current);
      }
      return;
    }

    if (type == 'message.edited' && payload['conversation_id'] == conversationId) {
      final mid = payload['message_id'] as String?;
      final content = (payload['content'] as Map?)?.cast<String, dynamic>();
      if (mid == null || content == null) return;
      final current = [...?state.value];
      final idx = current.indexWhere((m) => m.id == mid);
      if (idx >= 0) {
        current[idx] = current[idx].copyWith(content: content, edited: true);
        state = AsyncData(current);
      }
      return;
    }

    if (type == 'reaction.update' && payload['conversation_id'] == conversationId) {
      final mid = payload['message_id'] as String?;
      if (mid == null) return;
      final reactions = [
        for (final r in (payload['reactions'] as List? ?? const []))
          Reaction.fromJson((r as Map).cast<String, dynamic>())
      ];
      final current = [...?state.value];
      final idx = current.indexWhere((m) => m.id == mid);
      if (idx >= 0) {
        current[idx] = current[idx].copyWith(reactions: reactions);
        state = AsyncData(current);
      }
      return;
    }

    if (type == 'message.ack') {
      // 낙관적 메시지를 서버 ID로 확정
      final clientMsgId = payload['client_msg_id'] as String?;
      final messageId = payload['message_id'] as String?;
      if (clientMsgId == null || messageId == null) return;
      final current = [...?state.value];
      final idx = current.indexWhere((m) => m.id == clientMsgId);
      if (idx >= 0) {
        current[idx] = current[idx].copyWith(id: messageId, pending: false);
        state = AsyncData(current);
      }
      return;
    }

    if (type == 'sync.batch') {
      for (final e in (payload['events'] as List? ?? const [])) {
        _onEvent(e as Map<String, dynamic>);
      }
      return;
    }

    // 봇 응답 pseudo-스트리밍 이벤트는 의도적으로 무시한다.
    // 처리 중 표시는 상단 '생각 중' 인디케이터(botStatusProvider)가 담당하고,
    // 최종 응답은 message.new 경로로만 대화창에 남긴다. 중간 델타 텍스트 버블은
    // 만들지 않으므로(생성/누적/제거 없음) 도착 시 스트리밍 이벤트를 no-op 처리.
    if (type == 'bot.stream_start' ||
        type == 'bot.stream_chunk' ||
        type == 'bot.stream_end') {
      return;
    }
  }

  /// 낙관적 전송: 즉시 화면에 추가 → ack로 확정.
  void sendText(String text, {String? replyTo, String? actionId}) {
    final auth = ref.read(authProvider);
    final clientMsgId = _uuid.v4();
    final optimistic = Message(
      id: clientMsgId,
      conversationId: conversationId,
      sender: Sender(id: auth.userId ?? '', kind: 'user', nickname: auth.nickname ?? ''),
      content: {'type': 'text', 'text': text},
      createdAt: DateTime.now(),
      pending: true,
    );
    state = AsyncData([...?state.value, optimistic]);
    ref.read(wsClientProvider).sendMessage(
          clientMsgId: clientMsgId,
          conversationId: conversationId,
          content: {'type': 'text', 'text': text},
          replyTo: replyTo,
          actionId: actionId,
        );
  }

  /// 이미지 첨부 전송: 업로드로 받은 attachment_id를 image 콘텐츠로 낙관적 전송.
  /// 콘텐츠 형태 {"type":"image","attachment_id":...}는 서버 worker가 봇에 전달한다.
  void sendImage(String attachmentId, {String? replyTo}) {
    final auth = ref.read(authProvider);
    final clientMsgId = _uuid.v4();
    final content = {'type': 'image', 'attachment_id': attachmentId};
    final optimistic = Message(
      id: clientMsgId,
      conversationId: conversationId,
      sender: Sender(id: auth.userId ?? '', kind: 'user', nickname: auth.nickname ?? ''),
      content: content,
      createdAt: DateTime.now(),
      pending: true,
    );
    state = AsyncData([...?state.value, optimistic]);
    ref.read(wsClientProvider).sendMessage(
          clientMsgId: clientMsgId,
          conversationId: conversationId,
          content: content,
          replyTo: replyTo,
        );
  }

  /// 앨범(다중 사진) 전송: 업로드로 받은 attachment_id 목록을 album 콘텐츠로 낙관적 전송.
  /// 1장이면 기존 image 경로(sendImage)를 재사용하고, 2장 이상이면
  /// {"type":"album","attachment_ids":[...]} 콘텐츠로 보낸다(서버 계약).
  void sendAlbum(List<String> attachmentIds, {String? replyTo}) {
    if (attachmentIds.isEmpty) return;
    if (attachmentIds.length == 1) {
      sendImage(attachmentIds.first, replyTo: replyTo);
      return;
    }
    final auth = ref.read(authProvider);
    final clientMsgId = _uuid.v4();
    final content = {'type': 'album', 'attachment_ids': attachmentIds};
    final optimistic = Message(
      id: clientMsgId,
      conversationId: conversationId,
      sender: Sender(id: auth.userId ?? '', kind: 'user', nickname: auth.nickname ?? ''),
      content: content,
      createdAt: DateTime.now(),
      pending: true,
    );
    state = AsyncData([...?state.value, optimistic]);
    ref.read(wsClientProvider).sendMessage(
          clientMsgId: clientMsgId,
          conversationId: conversationId,
          content: content,
          replyTo: replyTo,
        );
  }

  /// 내 메시지 삭제 (소프트). 낙관적으로 표시 후 REST 호출. 서버가 message.deleted 팬아웃.
  Future<void> deleteMessage(String messageId) async {
    final current = [...?state.value];
    final idx = current.indexWhere((m) => m.id == messageId);
    if (idx >= 0) {
      current[idx] = current[idx].copyWith(deleted: true, content: {'type': 'deleted'});
      state = AsyncData(current);
    }
    try {
      await ref.read(apiClientProvider).delete('/messages/$messageId');
    } catch (_) {}
  }

  /// 내 메시지 편집. 낙관적 반영 후 PATCH. 서버가 message.edited 팬아웃.
  Future<void> editMessage(String messageId, String text) async {
    final current = [...?state.value];
    final idx = current.indexWhere((m) => m.id == messageId);
    if (idx >= 0) {
      current[idx] = current[idx]
          .copyWith(content: {...current[idx].content, 'text': text}, edited: true);
      state = AsyncData(current);
    }
    try {
      await ref.read(apiClientProvider).patch('/messages/$messageId', {'text': text});
    } catch (_) {}
  }

  /// 메시지를 다른 대화로 전달.
  Future<void> forwardMessage(String messageId, String toConversationId) async {
    try {
      await ref
          .read(apiClientProvider)
          .post('/messages/$messageId/forward', {'conversation_id': toConversationId});
    } catch (_) {}
  }

  Future<void> pinMessage(String messageId) async {
    try {
      await ref
          .read(apiClientProvider)
          .post('/conversations/$conversationId/pin', {'message_id': messageId});
    } catch (_) {}
  }

  Future<void> unpin() async {
    try {
      await ref.read(apiClientProvider).delete('/conversations/$conversationId/pin');
    } catch (_) {}
  }

  /// 이모지 반응 토글. 서버가 reaction.update를 팬아웃하므로 그걸로 최종 반영.
  Future<void> toggleReaction(String messageId, String emoji) async {
    final api = ref.read(apiClientProvider);
    final myId = ref.read(authProvider).userId;
    final msg = state.value?.firstWhere(
      (m) => m.id == messageId,
      orElse: () => const Message(
          id: '', conversationId: '', sender: Sender(id: '', kind: '', nickname: ''), content: {}),
    );
    if (msg == null || msg.id.isEmpty) return;
    final mine = msg.reactions.any((r) => r.emoji == emoji && r.mine(myId));
    try {
      if (mine) {
        await api.delete('/messages/$messageId/reactions/${Uri.encodeComponent(emoji)}');
      } else {
        await api.post('/messages/$messageId/reactions', {'emoji': emoji});
      }
    } catch (_) {}
  }
}

/// 답장 대상 메시지 (대화별). null이면 일반 전송.
final replyTargetProvider =
    NotifierProvider.family<ReplyTargetNotifier, Message?, String>(ReplyTargetNotifier.new);

class ReplyTargetNotifier extends Notifier<Message?> {
  ReplyTargetNotifier(this.conversationId);

  final String conversationId;

  @override
  Message? build() => null;

  void set(Message? m) => state = m;
  void clear() => state = null;
}

/// 편집 중인 메시지 (대화별). null이면 일반 전송.
final editingTargetProvider =
    NotifierProvider.family<EditingTargetNotifier, Message?, String>(EditingTargetNotifier.new);

class EditingTargetNotifier extends Notifier<Message?> {
  EditingTargetNotifier(this.conversationId);

  final String conversationId;

  @override
  Message? build() => null;

  void set(Message? m) => state = m;
  void clear() => state = null;
}

/// 대화 내 메시지 검색.
final messageSearchProvider = FutureProvider.autoDispose
    .family<List<Message>, ({String conversationId, String query})>((ref, args) async {
  if (args.query.trim().isEmpty) return [];
  final res = await ref.read(apiClientProvider).get(
    '/conversations/${args.conversationId}/messages/search',
    query: {'q': args.query},
  );
  return [
    for (final m in res['messages'] as List) Message.fromJson(m as Map<String, dynamic>)
  ];
});

/// 상대가 읽은 마지막 메시지 ID (대화별). read.update를 수신해 갱신.
/// ULID는 시간순 정렬이므로 이 값 이상의 내 메시지는 "읽음"으로 표시할 수 있다.
final readReceiptProvider =
    NotifierProvider.family<ReadReceiptNotifier, String?, String>(ReadReceiptNotifier.new);

class ReadReceiptNotifier extends Notifier<String?> {
  ReadReceiptNotifier(this.conversationId);

  final String conversationId;
  StreamSubscription? _sub;

  @override
  String? build() {
    final myId = ref.read(authProvider).userId;
    _sub = ref.watch(wsClientProvider).events.listen((evt) {
      if (evt['type'] != 'read.update') return;
      final p = (evt['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
      if (p['conversation_id'] != conversationId || p['user_id'] == myId) return;
      final lr = p['last_read_message_id'] as String?;
      if (lr == null) return;
      if (state == null || state!.compareTo(lr) < 0) state = lr;
    });
    ref.onDispose(() => _sub?.cancel());
    return null;
  }
}

/// WS 연결 상태(연결됨=true). 최초/연결 시도 전(스트림 무발신)에는 앱 셸이
/// true로 간주해 배너를 숨긴다. 끊기면 false → 상단 재연결 배너 노출,
/// 재연결(auth.ok) 시 true로 자동 복구되어 숨김.
final wsConnectedProvider = StreamProvider<bool>((ref) {
  return ref.watch(wsClientProvider).connectionStatus;
});

/// 봇 상태 (thinking 표시).
final botStatusProvider =
    StreamProvider.family<String?, String>((ref, conversationId) {
  return ref.watch(wsClientProvider).events.map((evt) {
    if (evt['type'] != 'bot.status') return null;
    final p = (evt['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (p['conversation_id'] != conversationId) return null;
    final s = p['state'] as String?;
    return s == 'done' ? null : s;
  });
});
