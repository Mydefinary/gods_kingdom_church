import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/models/models.dart';

void main() {
  group('Sender.fromJson', () {
    test('기본 필드 파싱', () {
      final s = Sender.fromJson({
        'id': 'user-1',
        'kind': 'user',
        'nickname': '홍길동',
      });
      expect(s.id, 'user-1');
      expect(s.kind, 'user');
      expect(s.nickname, '홍길동');
      expect(s.isBot, false);
    });

    test('bot kind → isBot true', () {
      final s = Sender.fromJson({
        'id': 'bot-1',
        'kind': 'bot',
        'nickname': '세바스찬',
      });
      expect(s.isBot, true);
    });

    test('kind 누락 → user 기본값', () {
      final s = Sender.fromJson({'id': 'u1', 'nickname': '테스트'});
      expect(s.kind, 'user');
    });

    test('nickname 누락 → 빈 문자열', () {
      final s = Sender.fromJson({'id': 'u1', 'kind': 'user'});
      expect(s.nickname, '');
    });
  });

  group('Reaction.fromJson', () {
    test('기본 파싱', () {
      final r = Reaction.fromJson({
        'emoji': '👍',
        'user_ids': ['u1', 'u2'],
      });
      expect(r.emoji, '👍');
      expect(r.count, 2);
      expect(r.mine('u1'), true);
      expect(r.mine('u3'), false);
    });

    test('user_ids 누락 → 빈 리스트', () {
      final r = Reaction.fromJson({'emoji': '❤️'});
      expect(r.count, 0);
      expect(r.mine(null), false);
    });
  });

  group('Message.fromJson', () {
    Map<String, dynamic> baseMsg() => {
          'message_id': 'msg-1',
          'conversation_id': 'conv-1',
          'sender': {'id': 'u1', 'kind': 'user', 'nickname': '테스트'},
          'content': {'type': 'text', 'text': '안녕'},
        };

    test('필수 필드 파싱', () {
      final m = Message.fromJson(baseMsg());
      expect(m.id, 'msg-1');
      expect(m.conversationId, 'conv-1');
      expect(m.text, '안녕');
      expect(m.contentType, 'text');
      expect(m.deleted, false);
      expect(m.edited, false);
      expect(m.pending, false);
    });

    test('deleted/edited 파싱', () {
      final j = baseMsg()
        ..['deleted'] = true
        ..['edited'] = true;
      final m = Message.fromJson(j);
      expect(m.deleted, true);
      expect(m.edited, true);
    });

    test('reactions 파싱', () {
      final j = baseMsg()
        ..['reactions'] = [
          {'emoji': '👍', 'user_ids': ['u1']},
          {'emoji': '❤️', 'user_ids': ['u2', 'u3']},
        ];
      final m = Message.fromJson(j);
      expect(m.reactions.length, 2);
      expect(m.reactions[0].emoji, '👍');
      expect(m.reactions[1].count, 2);
    });

    test('reply_preview 파싱', () {
      final j = baseMsg()
        ..['reply_to'] = 'msg-0'
        ..['reply_preview'] = {'nickname': '홍길동', 'text': '원본 메시지'};
      final m = Message.fromJson(j);
      expect(m.replyTo, 'msg-0');
      expect(m.replyPreview?.nickname, '홍길동');
      expect(m.replyPreview?.text, '원본 메시지');
    });

    test('created_at 파싱', () {
      final j = baseMsg()..['created_at'] = '2024-06-01T10:00:00.000Z';
      final m = Message.fromJson(j);
      expect(m.createdAt, isNotNull);
      expect(m.createdAt!.year, 2024);
    });

    test('card getter — content에 card 없으면 null', () {
      final m = Message.fromJson(baseMsg());
      expect(m.card, isNull);
    });

    test('card getter — content에 card 있으면 BotCard 반환', () {
      final j = baseMsg()
        ..['content'] = {
          'type': 'card',
          'card': {
            'card_type': 'link_summary',
            'fallback_text': '링크 요약',
            'title': '제목',
            'body': '본문',
            'source_url': 'https://example.com',
          }
        };
      final m = Message.fromJson(j);
      expect(m.card, isNotNull);
      expect(m.card!.cardType, 'link_summary');
      expect(m.card!.title, '제목');
      expect(m.card!.body, '본문');
      expect(m.card!.sourceUrl, 'https://example.com');
    });

    test('copyWith — id/pending 변경', () {
      final m = Message.fromJson(baseMsg());
      final m2 = m.copyWith(id: 'msg-2', pending: true);
      expect(m2.id, 'msg-2');
      expect(m2.pending, true);
      expect(m2.conversationId, m.conversationId);
    });
  });

  group('Conversation.fromJson', () {
    Map<String, dynamic> baseConv() => {
          'id': 'conv-1',
          'type': 'dm',
        };

    test('필수 필드 파싱', () {
      final c = Conversation.fromJson(baseConv());
      expect(c.id, 'conv-1');
      expect(c.type, 'dm');
      expect(c.isBotDm, false);
      expect(c.unreadCount, 0);
      expect(c.muted, false);
      expect(c.pinned, false);
      expect(c.archived, false);
    });

    test('bot_dm → isBotDm true', () {
      final c = Conversation.fromJson({'id': 'c', 'type': 'bot_dm'});
      expect(c.isBotDm, true);
    });

    test('선택 필드 파싱', () {
      final j = baseConv()
        ..['title'] = '그룹 채팅'
        ..['unread_count'] = 5
        ..['muted'] = true
        ..['pinned'] = true
        ..['archived'] = false;
      final c = Conversation.fromJson(j);
      expect(c.title, '그룹 채팅');
      expect(c.unreadCount, 5);
      expect(c.muted, true);
      expect(c.pinned, true);
    });

    test('last_message 파싱', () {
      final j = baseConv()
        ..['last_message'] = {
          'message_id': 'msg-1',
          'conversation_id': 'conv-1',
          'sender': {'id': 'u1', 'kind': 'user', 'nickname': '사용자'},
          'content': {'type': 'text', 'text': '마지막 메시지'},
        };
      final c = Conversation.fromJson(j);
      expect(c.lastMessage, isNotNull);
      expect(c.lastMessage!.text, '마지막 메시지');
    });
  });

  group('BotCard.fromJson', () {
    test('기본 필드 파싱', () {
      final card = BotCard.fromJson({
        'card_type': 'info',
        'fallback_text': '정보 카드',
        'title': '제목',
      });
      expect(card.cardType, 'info');
      expect(card.fallbackText, '정보 카드');
      expect(card.title, '제목');
    });

    test('rows 파싱', () {
      final card = BotCard.fromJson({
        'card_type': 'table',
        'fallback_text': '',
        'rows': [
          {'label': '이름', 'value': '홍길동'},
          {'label': '나이', 'value': '30'},
        ],
      });
      expect(card.rows.length, 2);
      expect(card.rows[0].label, '이름');
      expect(card.rows[0].value, '홍길동');
    });

    test('actions 파싱', () {
      final card = BotCard.fromJson({
        'card_type': 'action',
        'fallback_text': '',
        'actions': [
          {'action_id': 'a1', 'label': '확인', 'kind': 'quick_reply'},
        ],
      });
      expect(card.actions.length, 1);
      expect(card.actions[0].label, '확인');
    });
  });
}
