import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';

/// WS 연결·30초 heartbeat·지수 백오프 재접속·sync 커서 관리.
/// 계약: docs/protocol.md — 모르는 type은 무시, 재접속 시 sync.request(cursor).
class WsClient {
  WsClient({required this.tokenProvider, this.onAuthFailed});

  /// 재접속 시마다 최신 access token을 가져온다 (만료 대응).
  final Future<String?> Function() tokenProvider;

  /// 인증 실패(4401)로 끊겼을 때 호출 — 토큰을 refresh하고 성공 여부 반환.
  /// 재연결 전에 새 토큰을 확보하기 위함.
  final Future<bool> Function()? onAuthFailed;

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get events => _events.stream;

  final _status = StreamController<bool>.broadcast();
  Stream<bool> get connectionStatus => _status.stream;

  WebSocketChannel? _channel;
  Timer? _heartbeat;
  bool _closed = false;
  int _retry = 0;

  /// 첫 프레임 인증(auth.ok) 완료 여부. 완료 전까지는 auth 이외 프레임을 무시한다.
  bool _authed = false;

  /// 마지막으로 수신한 message_id — 갭 복구 커서.
  String? syncCursor;

  Future<void> connect() async {
    _closed = false;
    await _open();
  }

  Future<void> _open() async {
    if (_closed) return;
    final token = await tokenProvider();
    if (token == null) return;
    try {
      // 토큰은 URL 쿼리파람이 아닌 첫 텍스트 프레임으로 보낸다
      // (액세스/터널 로그에 JWT가 남는 것을 방지 — 첫 프레임 인증).
      final channel = WebSocketChannel.connect(Uri.parse('${AppConfig.wsBase}/ws'));
      await channel.ready;
      _channel = channel;
      _authed = false;
      // accept 직후 auth 프레임 전송. 서버의 auth.ok 수신 후에야 연결을 활성화한다.
      channel.sink.add(jsonEncode({'type': 'auth', 'token': token}));
      channel.stream.listen(_onData, onDone: _onDisconnect, onError: (_) {});
    } catch (_) {
      _onDisconnect();
    }
  }

  /// 강제 재연결 (앱 포그라운드 복귀 등). 끊고 즉시 다시 연결.
  Future<void> reconnect() async {
    _retry = 0;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    await _open();
  }

  void _onData(dynamic raw) {
    // 비정상 프레임(비-JSON·형식 불일치)은 조용히 무시한다 — 파싱 예외가
    // stream listener를 죽여 연결이 끊기는 것을 막는다(로그만 남김).
    Map<String, dynamic> evt;
    try {
      evt = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (e) {
      if (kDebugMode) debugPrint('WS: 프레임 파싱 실패, 무시함: $e');
      return;
    }
    final type = evt['type'] as String? ?? '';
    // 첫 프레임 인증: auth.ok 이전에는 오직 auth.ok만 처리하고
    // 그 외 프레임은 방어적으로 무시한다.
    if (!_authed) {
      if (type == 'auth.ok') {
        _authed = true;
        _retry = 0;
        _status.add(true);
        _startHeartbeat();
        if (syncCursor != null) {
          send('sync.request', {'cursor': syncCursor});
        }
      }
      return;
    }
    if (type == 'message.new') {
      final id = evt['payload']?['message_id'] as String?;
      if (id != null && (syncCursor == null || id.compareTo(syncCursor!) > 0)) {
        syncCursor = id;
      }
    }
    if (type == 'sync.batch') {
      final next = evt['payload']?['next_cursor'] as String?;
      if (next != null) syncCursor = next;
    }
    _events.add(evt);
  }

  void _onDisconnect() {
    _heartbeat?.cancel();
    final wasAuthFail = _channel?.closeCode == 4401;
    _channel = null;
    _authed = false;
    _status.add(false);
    if (_closed) return;
    // 4401(토큰 만료/무효)이면 먼저 토큰을 갱신한 뒤 즉시 재연결한다.
    if (wasAuthFail && onAuthFailed != null) {
      onAuthFailed!().then((ok) {
        if (!_closed) Timer(const Duration(milliseconds: 300), _open);
      });
      return;
    }
    final delay = Duration(seconds: min(30, pow(2, _retry).toInt()));
    _retry++;
    Timer(delay, _open);
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    // Cloudflare Tunnel idle 100초 제한 대응 — 30초 ping
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
      send('ping', {});
    });
  }

  void send(String type, Map<String, dynamic> payload) {
    _channel?.sink.add(jsonEncode({'type': type, 'payload': payload}));
  }

  void sendMessage({
    required String clientMsgId,
    required String conversationId,
    required Map<String, dynamic> content,
    String? replyTo,
    String? actionId,
  }) {
    send('message.send', {
      'client_msg_id': clientMsgId,
      'conversation_id': conversationId,
      'content': content,
      'reply_to': ?replyTo,
      'action_id': ?actionId,
    });
  }

  void markRead(String conversationId, String lastReadMessageId) {
    send('read.mark', {
      'conversation_id': conversationId,
      'last_read_message_id': lastReadMessageId,
    });
  }

  Future<void> close() async {
    _closed = true;
    _heartbeat?.cancel();
    await _channel?.sink.close();
    _channel = null;
    _status.add(false);
  }
}
