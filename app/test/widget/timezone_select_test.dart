// ──────────────────────────────────────────────
// timezone_select_test.dart
//
// 타임존 선택(가입·프로필 공통) 위젯 테스트.
//
// 검증:
//  - 프로필 화면: 타임존 타일 탭 → 피커 선택 → PATCH /me 에 timezone 전달
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/widgets/timezones.dart';
import 'package:church_app/features/profile/profile_screen.dart';

import '../helpers/fake_api_client.dart';
import '../helpers/l10n_app.dart';

/// patch 호출의 경로·body를 기록하는 Fake(프로필 타임존 변경 검증용).
class _RecordingApi extends FakeApiClient {
  _RecordingApi(this._me);
  final Map<String, dynamic> _me;

  final List<({String path, Map<String, dynamic> body})> patches = [];

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    if (path == '/me') return _me;
    if (path == '/dm-requests/incoming/count') return {'count': 0};
    return const {};
  }

  @override
  Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> body) async {
    patches.add((path: path, body: body));
    return _me;
  }
}

void main() {
  testWidgets('프로필 화면: 타임존 타일 탭 → 선택 → PATCH /me 로 timezone 저장',
      (tester) async {
    final api = _RecordingApi({
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'allow_all_dm': false,
      'avatar_url': null,
      'avatar_original_url': null,
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: const L10nApp(home: ProfileScreen()),
    ));
    await tester.pumpAndSettle();

    // 보기 모드의 타임존 타일 탭.
    await tester.tap(find.text('${timezoneLabel('Asia/Seoul')} · 생일·알림 시각 기준'));
    await tester.pumpAndSettle();
    expect(find.text('타임존 선택'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'New_York');
    await tester.pumpAndSettle();
    await tester.tap(find.text('America/New_York'));
    await tester.pumpAndSettle();

    final patch = api.patches.firstWhere((p) => p.path == '/me');
    expect(patch.body['timezone'], 'America/New_York');
  });
}
