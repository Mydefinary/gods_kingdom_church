import 'dart:async';

import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/admin/pending_signups_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// `/members/pending`·approve·reject를 흉내 내는 ApiClient.
class _AdminApi extends ApiClient {
  _AdminApi({required this.items, this.getError, this.postError});

  List<Map<String, dynamic>> items;
  Object? getError;
  Object? postError;
  Completer<void>? getGate;
  final posts = <(String, Map<String, dynamic>)>[];
  int gets = 0;

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    expect(path, '/members/pending');
    gets++;
    if (getGate != null) await getGate!.future;
    if (getError != null) throw getError!;
    return {'items': items};
  }

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    posts.add((path, body));
    if (postError != null) throw postError!;
    // 서버처럼 처리된 계정은 대기 목록에서 빠진다.
    final id = path.split('/')[2];
    items = [for (final i in items) if (i['id'] != id) i];
    return {'user_id': id};
  }
}

Map<String, dynamic> _item(String id, String nick, {String? email}) => {
      'id': id,
      'user_id': id,
      'nickname': nick,
      'email': email,
      'created_at': '2026-12-01T09:00:00+00:00',
    };

Widget _app(ApiClient api) => ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const PendingSignupsScreen(),
      ),
    );

void main() {
  testWidgets('로딩 → 목록: 이름·이메일·신청일·승인/거절 버튼', (tester) async {
    final api = _AdminApi(items: [
      _item('u1', '김새가족', email: 'k***@example.com'),
      _item('u2', '이교인'),
    ])
      ..getGate = Completer<void>();
    await tester.pumpWidget(_app(api));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    api.getGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('김새가족'), findsOneWidget);
    expect(find.text('이교인'), findsOneWidget);
    expect(find.textContaining('k***@example.com'), findsOneWidget);
    expect(find.textContaining('신청 2026-12-'), findsNWidgets(2));
    expect(find.textContaining('대기 2건'), findsOneWidget);
    expect(find.byKey(const ValueKey('approve-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('reject-u2')), findsOneWidget);
  });

  testWidgets('빈 상태 안내', (tester) async {
    await tester.pumpWidget(_app(_AdminApi(items: [])));
    await tester.pumpAndSettle();
    expect(find.text(PendingSignupsScreen.emptyText), findsOneWidget);
  });

  testWidgets('오류 상태 → 다시 시도로 복구', (tester) async {
    final api = _AdminApi(items: [_item('u1', '김새가족')], getError: ApiException(500, 'boom'));
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    expect(find.text(PendingSignupsScreen.loadErrorText), findsOneWidget);

    api.getError = null;
    await tester.tap(find.byIcon(Icons.refresh).last);
    await tester.pumpAndSettle();
    expect(find.text('김새가족'), findsOneWidget);
  });

  testWidgets('403이면 권한 안내', (tester) async {
    await tester.pumpWidget(
        _app(_AdminApi(items: [], getError: ApiException(403, 'forbidden'))));
    await tester.pumpAndSettle();
    expect(find.text(PendingSignupsScreen.forbiddenText), findsOneWidget);
  });

  testWidgets('승인: 이름 확인 후 POST approve(name·member 역할) → 목록에서 빠짐', (tester) async {
    final api = _AdminApi(items: [_item('u1', '김새가족'), _item('u2', '이교인')]);
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('approve-u1')));
    await tester.pumpAndSettle();
    expect(find.text('가입을 승인할까요?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '김은혜');
    await tester.tap(find.widgetWithText(FilledButton, '승인').last);
    await tester.pumpAndSettle();

    expect(api.posts.single.$1, '/members/u1/approve');
    expect(api.posts.single.$2, {'name': '김은혜', 'roles': ['member']});
    expect(find.text('김은혜님을 승인했어요.'), findsOneWidget);
    expect(find.text('김새가족'), findsNothing);
    expect(find.text('이교인'), findsOneWidget);
  });

  testWidgets('승인 취소하면 요청하지 않는다', (tester) async {
    final api = _AdminApi(items: [_item('u1', '김새가족')]);
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('approve-u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(api.posts, isEmpty);
    expect(find.text('김새가족'), findsOneWidget);
  });

  testWidgets('거절: 확인 후 POST reject → 빈 상태', (tester) async {
    final api = _AdminApi(items: [_item('u2', '이교인')]);
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reject-u2')));
    await tester.pumpAndSettle();
    expect(find.text('가입을 거절할까요?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '거절'));
    await tester.pumpAndSettle();

    expect(api.posts.single.$1, '/members/u2/reject');
    expect(find.text('이교인님의 가입을 거절했어요.'), findsOneWidget);
    expect(find.text(PendingSignupsScreen.emptyText), findsOneWidget);
  });

  testWidgets('처리 실패(403)는 안내하고 목록을 유지', (tester) async {
    final api = _AdminApi(
        items: [_item('u1', '김새가족')], postError: ApiException(403, 'forbidden'));
    await tester.pumpWidget(_app(api));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('approve-u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '승인').last);
    await tester.pumpAndSettle();
    expect(find.text('승인 권한이 없어요.'), findsOneWidget);
    expect(find.text('김새가족'), findsOneWidget);
  });
}
