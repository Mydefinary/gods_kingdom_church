import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';

/// "교회에 물어보기" 대화 한 턴. 서버 계약의 history 항목과 같은 모양이다.
class AskTurn {
  const AskTurn({required this.role, required this.content});

  /// 'user' 또는 'assistant'.
  final String role;
  final String content;

  Map<String, dynamic> toJson() => {'role': role, 'content': content};
}

/// 실패 종류 — 화면이 종류별 안내 문구를 고른다.
enum AskFailure { rateLimited, unavailable, invalid, timeout, network }

class AskChurchException implements Exception {
  AskChurchException(this.kind, [this.detail, this.retryAfter]);

  final AskFailure kind;

  /// 서버가 준 한국어 안내(`detail`). 없으면 null.
  final String? detail;

  /// 429일 때 `Retry-After` 헤더의 대기 시간. 헤더가 없으면 null.
  final Duration? retryAfter;

  @override
  String toString() => 'AskChurchException($kind, $detail, $retryAfter)';
}

/// 공개 AI 챗봇 API 호출(`POST /api/v1/ai-admin/chat`). 로그인 불필요.
///
/// OpenAPI 생성 클라이언트가 아직 없어 기존 [ApiClient] 위에 손으로 쓴 얇은 호출이다.
/// Dart 클라이언트 자동 생성(PRD 7.5)이 들어오면 그쪽으로 교체한다.
///
/// 429는 [ApiException.retryAfter](`Retry-After` 헤더)를 함께 넘겨 화면이 대기 시간을 보여 준다.
class AskChurchApi {
  AskChurchApi(this._api, {this.timeout = const Duration(seconds: 90)});

  final ApiClient _api;

  /// 로컬 12B 모델이라 답변에 10~60초가 걸릴 수 있어 넉넉히 잡는다.
  final Duration timeout;

  /// 서버에 보내는 이전 대화의 최대 개수(계약: 최근 6개).
  static const maxHistory = 6;

  /// 질문 최대 글자 수(계약: 1~500자).
  static const maxMessageLength = 500;

  Future<String> ask(String message, List<AskTurn> history) async {
    final recent = history.length > maxHistory
        ? history.sublist(history.length - maxHistory)
        : history;
    try {
      final res = await _api.post('/ai-admin/chat', {
        'message': message,
        'history': [for (final t in recent) t.toJson()],
      }).timeout(timeout);
      final reply = res['reply'];
      if (reply is String && reply.trim().isNotEmpty) return reply.trim();
      throw AskChurchException(AskFailure.unavailable);
    } on AskChurchException {
      rethrow;
    } on ApiException catch (e) {
      final detail = _detailOf(e.message);
      switch (e.status) {
        case 429:
          throw AskChurchException(AskFailure.rateLimited, detail, e.retryAfter);
        case 422:
          throw AskChurchException(AskFailure.invalid, null);
        case >= 500:
          throw AskChurchException(AskFailure.unavailable, detail);
        default:
          throw AskChurchException(AskFailure.network, detail);
      }
    } on TimeoutException {
      throw AskChurchException(AskFailure.timeout);
    } catch (_) {
      throw AskChurchException(AskFailure.network);
    }
  }

  /// FastAPI 오류 본문 `{"detail": "..."}`에서 문자열 detail만 꺼낸다(422의 목록형은 무시).
  static String? _detailOf(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map && j['detail'] is String) {
        final d = (j['detail'] as String).trim();
        return d.isEmpty ? null : d;
      }
    } catch (_) {}
    return null;
  }
}

final askChurchApiProvider =
    Provider<AskChurchApi>((ref) => AskChurchApi(ref.watch(apiClientProvider)));
