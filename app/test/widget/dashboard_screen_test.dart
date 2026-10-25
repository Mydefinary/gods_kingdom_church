import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/dashboard/dashboard_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(900, 1800);

  final fakeData = <String, dynamic>{
    'scope': 'me',
    'is_admin': false,
    'period': '202606',
    'days': 7,
    'tokens': {
      'total': {
        'input_tokens': 1000000,
        'output_tokens': 500000,
        'cache_read_tokens': 0,
        'total_tokens': 1500000,
        'cost_usd': 10.5,
      },
      'today': {
        'input_tokens': 2000,
        'output_tokens': 1000,
        'cache_read_tokens': 0,
        'total_tokens': 3000,
        'cost_usd': 0.05,
      },
      'timeline': [
        {'date': '2026-06-18', 'total_tokens': 1000, 'cost_usd': 0.01},
        {'date': '2026-06-19', 'total_tokens': 2000, 'cost_usd': 0.02},
        {'date': '2026-06-20', 'total_tokens': 0, 'cost_usd': 0.0},
      ],
    },
    'memory': {
      'total': 7,
      'by_kind': {'fact': 5, 'preference': 2},
    },
    'assistants_today': {'chat': 3, 'standing': 1},
    'jobs': {
      'pending': 1,
      'running': 0,
      'done': 12,
      'error': 2,
      'recent_failures': [
        {'id': 'j1', 'kind': 'chat', 'error': 'boom', 'created_at': null},
      ],
    },
    'standing_active': 4,
    'quota': {
      'period': '202606',
      'token_limit': 2000000,
      'tokens_used': 1500000,
      'remaining': 500000,
    },
  };

  Widget build({Map<String, dynamic>? data}) {
    return ProviderScope(
      overrides: [
        dashboardProvider.overrideWith((_) async => data ?? fakeData),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const DashboardScreen(),
      ),
    );
  }

  Future<void> _setBig(WidgetTester tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  testWidgets('요약 카드 라벨 표시', (tester) async {
    await _setBig(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    expect(find.text('메모리'), findsOneWidget);
    expect(find.text('헬스'), findsOneWidget);
  });

  testWidgets('메모리 총계 표시', (tester) async {
    await _setBig(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    // 메모리 카드 value = 7
    expect(find.text('7'), findsWidgets);
  });

  testWidgets('헬스 — 실패 있으면 "주의"', (tester) async {
    await _setBig(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    expect(find.text('주의'), findsOneWidget);
  });

  testWidgets('헬스 — 실패 0이면 "정상"', (tester) async {
    await _setBig(tester);
    final clean = Map<String, dynamic>.from(fakeData);
    clean['jobs'] = {
      'pending': 0,
      'running': 0,
      'done': 5,
      'error': 0,
      'recent_failures': [],
    };
    await tester.pumpWidget(build(data: clean));
    await tester.pumpAndSettle();

    expect(find.text('정상'), findsOneWidget);
    expect(find.textContaining('실패한 작업이 없어요'), findsOneWidget);
  });

  testWidgets('쿼터 % 표시 — 1.5M/2M = 75%', (tester) async {
    await _setBig(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    expect(find.text('이번 달 사용량'), findsOneWidget);
    expect(find.text('75% 사용'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsWidgets);
  });

  testWidgets('쿼터 — 한도 0(무료/미사용)이면 안내 문구만, 0 나눗셈 없음', (tester) async {
    await _setBig(tester);
    final free = Map<String, dynamic>.from(fakeData);
    free['quota'] = {
      'period': '202606',
      'token_limit': 0,
      'tokens_used': 0,
      'remaining': 0,
    };
    await tester.pumpWidget(build(data: free));
    await tester.pumpAndSettle();

    expect(find.text('아직 AI를 사용하지 않거나 구독이 필요해요'), findsOneWidget);
  });

  testWidgets('최근 실패 항목 표시', (tester) async {
    await _setBig(tester);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    expect(find.text('최근 실패'), findsOneWidget);
    expect(find.text('boom'), findsOneWidget);
  });
}
