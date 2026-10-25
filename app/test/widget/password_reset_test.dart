import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/features/auth/forgot_password_screen.dart';
import 'package:church_app/features/auth/reset_password_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_api_client.dart';

/// 호출된 경로를 기록하는 FakeApiClient — 엔드포인트 호출 검증용.
class _RecordingApiClient extends FakeApiClient {
  final List<String> calls = [];

  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    calls.add(path);
    return const {};
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget wrap(Widget child, _RecordingApiClient api) {
    return ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: MaterialApp(
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );
  }

  testWidgets('비밀번호 찾기 — 이메일 입력 후 전송하면 forgot-password 호출 + 안내 표시',
      (tester) async {
    final api = _RecordingApiClient();
    await tester.pumpWidget(wrap(const ForgotPasswordScreen(), api));
    await tester.pumpAndSettle();

    // "이메일이 로그인 아이디" 안내 문구
    expect(find.textContaining('로그인 아이디'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'someone@example.com');
    await tester.tap(find.text('재설정 링크 보내기'));
    await tester.pumpAndSettle();

    expect(api.calls, contains('/auth/forgot-password'));
    // 발송 후 확인 화면
    expect(find.text('메일을 확인해 주세요'), findsOneWidget);
  });

  testWidgets('비밀번호 찾기 — 잘못된 이메일이면 호출 없이 에러 표시', (tester) async {
    final api = _RecordingApiClient();
    await tester.pumpWidget(wrap(const ForgotPasswordScreen(), api));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'not-an-email');
    await tester.tap(find.text('재설정 링크 보내기'));
    await tester.pumpAndSettle();

    expect(api.calls, isEmpty);
    expect(find.textContaining('올바른 이메일'), findsOneWidget);
  });

  testWidgets('재설정 — 새 비번 입력 후 변경하면 reset-password 호출 + 완료 화면',
      (tester) async {
    final api = _RecordingApiClient();
    await tester.pumpWidget(
        wrap(const ResetPasswordScreen(token: 'valid-token'), api));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'newpassword456');
    await tester.enterText(fields.at(1), 'newpassword456');
    await tester.tap(find.text('비밀번호 변경'));
    await tester.pumpAndSettle();

    expect(api.calls, contains('/auth/reset-password'));
    expect(find.text('비밀번호가 변경됐어요'), findsOneWidget);
  });

  testWidgets('재설정 — 비번 불일치면 호출 없이 에러', (tester) async {
    final api = _RecordingApiClient();
    await tester.pumpWidget(
        wrap(const ResetPasswordScreen(token: 'valid-token'), api));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'newpassword456');
    await tester.enterText(fields.at(1), 'different789');
    await tester.tap(find.text('비밀번호 변경'));
    await tester.pumpAndSettle();

    expect(api.calls, isEmpty);
    expect(find.textContaining('일치하지 않'), findsOneWidget);
  });

  testWidgets('재설정 — 토큰 없는 링크면 안내 + 입력 폼 없음', (tester) async {
    final api = _RecordingApiClient();
    await tester.pumpWidget(wrap(const ResetPasswordScreen(token: null), api));
    await tester.pumpAndSettle();

    expect(find.textContaining('유효하지 않은'), findsOneWidget);
    // 비번 입력 필드는 렌더되지 않는다.
    expect(find.byType(TextField), findsNothing);
  });
}
