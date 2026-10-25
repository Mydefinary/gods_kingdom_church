import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/assistants/assistant_settings_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

/// BL-15 — 비서 설정 화면의 요금제별 커스터마이징 게이팅 위젯 테스트.
void main() {
  const bigScreen = Size(900, 1800);

  Map<String, dynamic> assistant({required List<String> level}) => {
        'key': 'health',
        'name': '건강 비서',
        'default_name': '건강 비서',
        'emoji': '💊',
        'description': '건강·약 관리',
        'is_main': false,
        'conversation_id': null,
        'custom_name': null,
        'custom_role': null,
        'custom_prompt': null,
        'custom_tools': null,
        'keywords': const [],
        'push_enabled': true,
        'notify_main': true,
        'customization_allowed': level.contains('role'),
        'customization_level': level,
        'available_tools': const [
          {'name': 'save_medication', 'label': '약 저장'},
          {'name': 'query_medications', 'label': '약 조회'},
        ],
        'avatar_url': null,
      };

  Widget build(Map<String, dynamic> a) => ProviderScope(
        child: MaterialApp(
          theme: Krds.light(),
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AssistantSettingsScreen(assistant: a),
        ),
      );

  Future<void> sizeAndPump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(w);
    await tester.pumpAndSettle();
  }

  testWidgets('Pro: 프롬프트·도구 섹션 표시 + 도구 체크박스 활성', (tester) async {
    await sizeAndPump(
      tester,
      build(assistant(level: ['name', 'avatar', 'role', 'prompt', 'tools'])),
    );

    expect(find.text('시스템 프롬프트'), findsOneWidget);
    expect(find.text('사용 도구'), findsOneWidget);
    // 도구 항목 표시
    expect(find.text('save_medication'), findsOneWidget);
    expect(find.text('query_medications'), findsOneWidget);

    // 자물쇠 아이콘 없음(권한 있음)
    expect(find.byIcon(Icons.lock_outline), findsNothing);

    // 체크박스 활성(onChanged != null)
    final cb = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile).first,
    );
    expect(cb.onChanged, isNotNull);
    expect(cb.value, isTrue); // 기본 전체 선택
  });

  testWidgets('Free: 프롬프트·도구 잠금(자물쇠) + 비활성', (tester) async {
    await sizeAndPump(tester, build(assistant(level: const [])));

    expect(find.text('시스템 프롬프트'), findsOneWidget);
    expect(find.text('사용 도구'), findsOneWidget);
    // 잠금 안내 문구
    expect(find.textContaining('프로 이상 구독'), findsWidgets);

    // 자물쇠 아이콘 표시(프롬프트·도구 2곳)
    expect(find.byIcon(Icons.lock_outline), findsNWidgets(2));

    // 체크박스 비활성(onChanged == null)
    final cb = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile).first,
    );
    expect(cb.onChanged, isNull);
  });

  testWidgets('Basic: 역할만 허용, 프롬프트·도구는 잠금', (tester) async {
    await sizeAndPump(
      tester,
      build(assistant(level: ['name', 'avatar', 'role'])),
    );

    // 역할 필드는 활성(자물쇠는 프롬프트·도구 2곳만)
    expect(find.byIcon(Icons.lock_outline), findsNWidgets(2));
    expect(find.textContaining('프로 이상 구독'), findsWidgets);

    // 도구 체크박스 비활성
    final cb = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile).first,
    );
    expect(cb.onChanged, isNull);
  });
}
