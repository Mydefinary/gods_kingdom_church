import 'dart:async';
import 'dart:convert';

import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistant/ask_church_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// POST 응답을 테스트가 정하는 ApiClient — 서버(`/ai-admin/chat`) 모킹.
class _ChatApi extends ApiClient {
  _ChatApi(this.handler);

  final Future<Map<String, dynamic>> Function(Map<String, dynamic> body) handler;
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) {
    calls.add((path, body));
    return handler(body);
  }
}

ApiException _err(int status, String detail) =>
    ApiException(status, jsonEncode({'detail': detail}));

Widget _app(ApiClient api) => ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: MaterialApp(theme: Krds.light(), home: const AskChurchScreen()),
    );

Future<void> _ask(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.byTooltip('보내기'));
  await tester.pump();
}

void main() {
  testWidgets('첫 화면: 예시 질문·안내 문구, 빈 입력이면 보내기 비활성', (tester) async {
    await tester.pumpWidget(_app(_ChatApi((_) async => {'reply': 'x'})));
    for (final q in AskChurchScreen.starters) {
      expect(find.text(q), findsOneWidget);
    }
    expect(find.text(AskChurchScreen.notice), findsOneWidget);
    final send = tester.widget<IconButton>(
        find.ancestor(of: find.byIcon(Icons.send), matching: find.byType(IconButton)));
    expect(send.onPressed, isNull);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.maxLength, 500);
  });

  testWidgets('성공: 대기 표시 → 답변 말풍선, 대기 중 보내기 비활성, history 전송',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    var n = 0;
    final api = _ChatApi((_) {
      n++;
      return n == 1 ? pending.future : Future.value({'reply': '주소는 준비 중이에요.'});
    });
    await tester.pumpWidget(_app(api));

    await _ask(tester, '예배 시간이 언제예요?');
    expect(find.textContaining(AskChurchScreen.waitingText), findsOneWidget);
    expect(find.text('예배 시간이 언제예요?'), findsOneWidget);
    // 대기 중에는 새 입력이 있어도 보내기 비활성.
    await tester.enterText(find.byType(TextField), '또 질문');
    await tester.pump();
    final send = tester.widget<IconButton>(
        find.ancestor(of: find.byIcon(Icons.send), matching: find.byType(IconButton)));
    expect(send.onPressed, isNull);

    pending.complete({'reply': '주일 오전 11시예요.'});
    await tester.pumpAndSettle();
    expect(find.textContaining(AskChurchScreen.waitingText), findsNothing);
    expect(find.text('주일 오전 11시예요.'), findsOneWidget);
    expect(api.calls.single.$1, '/ai-admin/chat');
    expect(api.calls.single.$2['history'], isEmpty);

    // 두 번째 질문은 앞선 대화를 history로 싣는다.
    await _ask(tester, '교회 위치가 어디예요?');
    await tester.pumpAndSettle();
    final history = api.calls.last.$2['history'] as List;
    expect(history, [
      {'role': 'user', 'content': '예배 시간이 언제예요?'},
      {'role': 'assistant', 'content': '주일 오전 11시예요.'},
    ]);
    expect(find.text('주소는 준비 중이에요.'), findsOneWidget);
  });

  testWidgets('예시 질문 칩을 누르면 바로 질문한다', (tester) async {
    final api = _ChatApi((_) async => {'reply': '처음 오시면 안내해 드려요.'});
    await tester.pumpWidget(_app(api));
    await tester.tap(find.text('처음 가면 어떻게 하나요?'));
    await tester.pumpAndSettle();
    expect(api.calls.single.$2['message'], '처음 가면 어떻게 하나요?');
    expect(find.text('처음 오시면 안내해 드려요.'), findsOneWidget);
  });

  testWidgets('429: 서버 안내를 대화 안에 보여 주고 다시 보낼 수 있다', (tester) async {
    var fail = true;
    final api = _ChatApi((_) async {
      if (fail) throw _err(429, '잠시 후 다시 시도해 주세요(요청 한도).');
      return {'reply': '좋아요.'};
    });
    await tester.pumpWidget(_app(api));
    await _ask(tester, '안녕하세요');
    await tester.pumpAndSettle();
    expect(find.text('잠시 후 다시 시도해 주세요(요청 한도).'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);

    // 실패한 질문은 다음 history에서 빠진다.
    fail = false;
    await _ask(tester, '다시 질문');
    await tester.pumpAndSettle();
    expect(api.calls.last.$2['history'], isEmpty);
    expect(find.text('좋아요.'), findsOneWidget);
  });

  testWidgets('429 + Retry-After: 대기 시간을 초·분 단위로 보여 준다', (tester) async {
    var retryAfter = '30';
    final api = _ChatApi((_) async => throw ApiException(
          429,
          jsonEncode({'detail': '잠시 후 다시 시도해 주세요(요청 한도).'}),
          headers: {'retry-after': retryAfter},
        ));
    await tester.pumpWidget(_app(api));
    await _ask(tester, '안녕하세요');
    await tester.pumpAndSettle();
    expect(find.text('질문이 너무 많아요. 약 30초 뒤 다시 시도해 주세요.'), findsOneWidget);
    // 헤더가 있으면 대기 시간 문구가 서버 detail보다 우선한다.
    expect(find.text('잠시 후 다시 시도해 주세요(요청 한도).'), findsNothing);

    retryAfter = '150'; // 2분 30초 → 올림해 약 3분
    await _ask(tester, '또 질문');
    await tester.pumpAndSettle();
    expect(find.text('질문이 너무 많아요. 약 3분 뒤 다시 시도해 주세요.'), findsOneWidget);
  });

  test('waitText: 초·분·시간 변환(올림, 최소 1초)', () {
    expect(AskChurchScreen.waitText(Duration.zero), '약 1초');
    expect(AskChurchScreen.waitText(const Duration(seconds: 59)), '약 59초');
    expect(AskChurchScreen.waitText(const Duration(seconds: 60)), '약 1분');
    expect(AskChurchScreen.waitText(const Duration(seconds: 61)), '약 2분');
    expect(AskChurchScreen.waitText(const Duration(hours: 2, minutes: 1)), '약 3시간');
  });

  test('ApiException.retryAfter: 초·HTTP 날짜·대소문자·잘못된 값', () {
    expect(ApiException(429, '', headers: {'retry-after': '42'}).retryAfter,
        const Duration(seconds: 42));
    expect(ApiException(429, '', headers: {'Retry-After': ' 7 '}).retryAfter,
        const Duration(seconds: 7));
    expect(ApiException(429, '').retryAfter, isNull);
    expect(ApiException(429, '', headers: {'retry-after': 'soon'}).retryAfter, isNull);
    expect(ApiException(429, '', headers: {'retry-after': '-5'}).retryAfter, isNull);
    final now = DateTime.utc(2026, 12, 6, 9, 0, 0);
    expect(ApiException.parseRetryAfter('Sun, 06 Dec 2026 09:01:30 GMT', now: now),
        const Duration(seconds: 90));
    expect(ApiException.parseRetryAfter('Sun, 06 Dec 2026 08:00:00 GMT', now: now),
        Duration.zero);
  });

  testWidgets('503: 서버 안내 표시, detail이 없으면 기본 문구', (tester) async {
    var withDetail = true;
    final api = _ChatApi((_) async {
      if (withDetail) throw _err(503, '지금은 AI가 쉬고 있어요.');
      throw ApiException(503, 'Service Unavailable');
    });
    await tester.pumpWidget(_app(api));
    await _ask(tester, '질문1');
    await tester.pumpAndSettle();
    expect(find.text('지금은 AI가 쉬고 있어요.'), findsOneWidget);

    withDetail = false;
    await _ask(tester, '질문2');
    await tester.pumpAndSettle();
    expect(find.text('지금은 답변을 드릴 수 없어요. 잠시 후 다시 시도해 주세요.'), findsOneWidget);
  });

  testWidgets('네트워크 오류: 연결 확인 안내', (tester) async {
    final api = _ChatApi((_) async => throw Exception('socket'));
    await tester.pumpWidget(_app(api));
    await _ask(tester, '질문');
    await tester.pumpAndSettle();
    expect(find.text('연결에 문제가 있어요. 인터넷 연결을 확인하고 다시 시도해 주세요.'), findsOneWidget);
  });
}
