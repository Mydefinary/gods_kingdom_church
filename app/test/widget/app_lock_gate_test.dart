// ──────────────────────────────────────────────
// app_lock_gate_test.dart
//
// 앱 잠금 게이트(BL-28/29) 위젯 검증:
//  - 잠금 ON+locked일 때 콘텐츠가 가려지고 잠금 화면이 표시된다(콘텐츠 비표시).
//  - 올바른 PIN 입력 시 게이트가 풀려 콘텐츠가 다시 보인다.
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/app_lock_controller.dart';
import 'package:church_app/core/auth/app_lock_store.dart';
import 'package:church_app/core/auth/biometric_auth.dart';
import 'package:church_app/core/auth/secure_token_store.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/auth/app_lock_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

const _secret = '비밀 콘텐츠';

Widget _app(ProviderContainer parentless) => UncontrolledProviderScope(
      container: parentless,
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AppLockGate(
          child: Scaffold(body: Center(child: Text(_secret))),
        ),
      ),
    );

ProviderContainer _container(AppLockStore store) => ProviderContainer(
      overrides: [
        appLockStoreProvider.overrideWithValue(store),
        // 생체 비활성 — PIN 경로만 테스트.
        biometricAuthProvider
            .overrideWithValue(FakeBiometricAuth(available: false)),
      ],
    );

void main() {
  testWidgets('잠금 ON+locked이면 콘텐츠 가림 → PIN 해제 시 콘텐츠 복귀',
      (tester) async {
    final store = AppLockStore(backend: InMemoryTokenBackend());
    await store.setEnabled(true);
    await store.setBiometricEnabled(false);
    await store.setPin('1234');

    final container = _container(store);
    addTearDown(container.dispose);

    // 로드 완료까지 대기(콜드 스타트 → 잠금).
    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    // 콘텐츠가 가려지고 잠금 화면.
    expect(find.text(_secret), findsNothing);
    expect(find.text('앱 잠금'), findsOneWidget);
    expect(find.text('해제'), findsOneWidget);

    // PIN 입력 후 해제.
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('해제'));
    await tester.pumpAndSettle();

    // 콘텐츠 복귀.
    expect(find.text(_secret), findsOneWidget);
  });

  testWidgets('잠금 OFF면 게이트 미동작(콘텐츠 즉시 표시)', (tester) async {
    final store = AppLockStore(backend: InMemoryTokenBackend());
    final container = _container(store);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    expect(find.text(_secret), findsOneWidget);
    expect(find.text('앱 잠금'), findsNothing);
  });
}
