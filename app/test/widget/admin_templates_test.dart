import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/admin/admin_providers.dart';
import 'package:church_app/features/admin/admin_templates_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(800, 1600);

  final fakeTemplates = [
    {
      'key': 'main',
      'name': '세바스찬',
      'emoji': '🤵',
      'description': '메인',
      'category': 'general',
      'persona': 'p',
      'allowed_tools': <String>[],
      'required_plan': 'free',
      'locale': 'ko',
      'is_main': true,
      'published': true,
      'version': 1,
      'is_protected': true,
    },
    {
      'key': 'finance',
      'name': '금융 비서',
      'emoji': '💰',
      'description': '돈 관리',
      'category': 'finance',
      'persona': 'p',
      'allowed_tools': ['save_memory'],
      'required_plan': 'pro',
      'locale': 'ko',
      'is_main': false,
      'published': false,
      'version': 2,
      'is_protected': false,
    },
  ];

  Widget build({required bool isAdmin}) {
    return ProviderScope(
      overrides: [
        isAdminProvider.overrideWithValue(isAdmin),
        adminTemplatesProvider.overrideWith((_) async => fakeTemplates),
        adminToolsProvider.overrideWith((_) async => ['save_memory', 'save_note']),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AdminTemplatesScreen(),
      ),
    );
  }

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(w);
    await tester.pumpAndSettle();
  }

  testWidgets('비운영자에게는 접근 차단 안내', (tester) async {
    await pump(tester, build(isAdmin: false));
    expect(find.text('운영자만 접근할 수 있어요.'), findsOneWidget);
    // 템플릿 목록·FAB 없음
    expect(find.text('금융 비서'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('운영자는 미게시 포함 전체 템플릿과 상태 칩을 본다', (tester) async {
    await pump(tester, build(isAdmin: true));
    expect(find.text('세바스찬'), findsOneWidget);
    expect(find.text('금융 비서'), findsOneWidget);
    // 게시 상태 칩
    expect(find.text('게시됨'), findsOneWidget); // main
    expect(find.text('초안'), findsOneWidget); // finance
    // 새 템플릿 FAB
    expect(find.text('새 템플릿'), findsOneWidget);
  });

  testWidgets('메인은 "메인" 칩, key·plan·version 표기', (tester) async {
    await pump(tester, build(isAdmin: true));
    expect(find.text('메인'), findsOneWidget);
    expect(find.text('finance · pro · v2'), findsOneWidget);
  });

  testWidgets('새 템플릿 FAB 탭 시 생성 폼(에디터) 열림', (tester) async {
    await pump(tester, build(isAdmin: true));
    await tester.tap(find.text('새 템플릿'));
    await tester.pumpAndSettle();
    expect(find.text('새 비서 템플릿'), findsOneWidget);
    // 도구 칩(레지스트리)
    expect(find.text('save_memory'), findsWidgets);
  });
}
