// ──────────────────────────────────────────────
// timezone_select_test.dart
//
// 타임존 선택(가입·프로필 공통) 위젯 테스트.
//
// 검증:
//  - 가입 화면: 타임존 항목 표시 → 탭 → 피커에서 선택 → 가입 요청 body에 timezone 포함
//  - 프로필 화면: 타임존 타일 탭 → 피커 선택 → PATCH /me 에 timezone 전달
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/widgets/timezones.dart';
import 'package:church_app/features/auth/login_screen.dart';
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

/// register 인자를 기록하는 가짜 AuthController(실제 HTTP·WS 미접속).
class _RecordingAuthController extends AuthController {
  String? capturedTimezone;
  bool registerCalled = false;

  @override
  AuthState build() => const AuthState(loading: false);

  @override
  Future<void> register({
    required String email,
    required String password,
    required String nickname,
    required String inviteCode,
    String? timezone,
    String? turnstileToken,
  }) async {
    registerCalled = true;
    capturedTimezone = timezone;
  }
}

void main() {
  testWidgets('가입 화면: 타임존 선택 후 register에 timezone 전달', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _RecordingApi(const {});
    final auth = _RecordingAuthController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith(() => auth),
      ],
      child: const L10nApp(home: LoginScreen()),
    ));
    await tester.pumpAndSettle();

    // 가입 모드로 전환.
    await tester.tap(find.text('초대코드로 가입하기'));
    await tester.pumpAndSettle();

    // 기본 타임존(서울) 라벨이 노출된다.
    expect(find.text(timezoneLabel(kDefaultTimezone)), findsOneWidget);

    // 타임존 항목 탭 → 피커 열림 → 도쿄 검색·선택.
    await tester.tap(find.text(timezoneLabel(kDefaultTimezone)));
    await tester.pumpAndSettle();
    expect(find.text('타임존 선택'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'Tokyo');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asia/Tokyo'));
    await tester.pumpAndSettle();

    // 선택값이 화면에 반영된다.
    expect(find.text(timezoneLabel('Asia/Tokyo')), findsOneWidget);

    // 필수 입력 후 가입.
    await tester.enterText(find.widgetWithText(TextField, '이메일'), 'a@b.com');
    await tester.enterText(find.widgetWithText(TextField, '비밀번호 (8자 이상)'), 'password123');
    await tester.enterText(find.widgetWithText(TextField, '닉네임'), '호아');
    await tester.enterText(find.widgetWithText(TextField, '초대코드'), 'FAMILY2026');
    await tester.tap(find.widgetWithText(FilledButton, '가입하기'));
    // 가입 성공 스낵바(4초)가 떠 settle 불가하므로 pump로만 진행.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(auth.registerCalled, isTrue);
    expect(auth.capturedTimezone, 'Asia/Tokyo');
  });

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
