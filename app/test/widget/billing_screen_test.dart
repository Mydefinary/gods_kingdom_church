import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/billing/billing_screen.dart';
import 'package:church_app/l10n/app_localizations.dart';

void main() {
  const bigScreen = Size(1000, 1600);

  // BL-14: 서버가 내려주는 모든 요금제를 화이트리스트 없이 노출(가격 오름차순, free 우선,
  // 협의 플랜은 뒤). Single($10·Haiku) 등 신규 플랜·새 명칭도 서버가 주면 자동 노출.
  // 일부러 price 역순으로 넣어 _orderedPlans 정렬을 검증한다.
  final fakePlans = [
    {
      'key': 'house',
      'label': 'House',
      'grade': 'senior',
      'price_krw': 29000,
      'token_limit': 6000000,
      'max_assistants': 8,
      'customization': ['name', 'avatar', 'role', 'prompt', 'tools'],
      'mcp_limit': 10,
    },
    {
      'key': 'enterprise',
      'label': '엔터프라이즈',
      'grade': 'senior',
      'price_krw': 0,
      'token_limit': 50000000,
      'max_assistants': null,
      'customization': ['name', 'avatar', 'role', 'prompt', 'tools'],
      'mcp_limit': 100,
    },
    {
      'key': 'single',
      'label': 'Single',
      'grade': 'junior',
      'price_krw': 13000,
      'token_limit': 800000,
      'max_assistants': 2,
      'customization': ['name', 'avatar'],
      'mcp_limit': 0,
    },
    {
      'key': 'free',
      'label': '무료',
      'grade': 'junior',
      'price_krw': 0,
      'token_limit': 200000,
      'max_assistants': 1,
      'customization': <String>[],
      'mcp_limit': 0,
    },
    {
      'key': 'family',
      'label': 'Family',
      'grade': 'senior',
      'price_krw': 9900,
      'token_limit': 1500000,
      'max_assistants': 3,
      'customization': ['name', 'avatar', 'role'],
      'mcp_limit': 1,
    },
  ];

  final fakeSub = {
    'plan': 'free',
    'canonical_plan': 'free',
    'grade': 'junior',
    'status': 'active',
    'max_assistants': 1,
    'active_assistants': 6,
    'usage': {'tokens_used': 1200, 'token_limit': 200000},
  };

  Widget buildWidget({
    List<Map<String, dynamic>>? plans,
    Map<String, dynamic>? sub,
  }) {
    return ProviderScope(
      overrides: [
        plansProvider.overrideWith((_) async => plans ?? fakePlans),
        subscriptionProvider.overrideWith((_) async => sub ?? fakeSub),
      ],
      child: MaterialApp(
        theme: Krds.light(),
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const BillingScreen(),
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

  testWidgets('서버가 주는 모든 라벨 표시 (free/single/family/house/enterprise)',
      (tester) async {
    await pump(tester, buildWidget());
    // 비교표 헤더 + 카드에 각 라벨이 나온다(화이트리스트 없음).
    expect(find.text('무료'), findsWidgets);
    expect(find.text('Single'), findsWidgets);
    expect(find.text('Family'), findsWidgets);
    expect(find.text('House'), findsWidgets);
    expect(find.text('엔터프라이즈'), findsWidgets);
  });

  testWidgets('신규 플랜(Single)도 화이트리스트 없이 자동 노출 + 가격 표시', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('Single'), findsWidgets);
    expect(find.text('13,000원'), findsWidgets);
  });

  testWidgets('비교표 행 라벨 — 비서 수·커스터마이징·가격', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('플랜 비교'), findsOneWidget);
    expect(find.text('활성 비서 수'), findsOneWidget);
    expect(find.text('커스터마이징'), findsOneWidget);
    expect(find.text('가격(월)'), findsOneWidget);
  });

  testWidgets('비서 수 상한 표시 — 무제한(enterprise)', (tester) async {
    await pump(tester, buildWidget());
    expect(find.textContaining('무제한'), findsWidgets);
  });

  testWidgets('현재 플랜 카드 + 활성 비서 수 표시', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('현재 플랜'), findsOneWidget);
    expect(find.textContaining('활성 비서 6'), findsOneWidget);
  });

  testWidgets('"사용 중" 강조 — 현재 플랜', (tester) async {
    await pump(tester, buildWidget());
    // 비교표 헤더 열 + 카드에 "사용 중"
    expect(find.text('사용 중'), findsWidgets);
  });

  testWidgets('유료 플랜 가격 표시 (9,900원 / 29,000원)', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('9,900원'), findsWidgets);
    expect(find.text('29,000원'), findsWidgets);
  });

  testWidgets('enterprise는 "문의" 버튼, 협의 표기', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('문의'), findsOneWidget);
    expect(find.textContaining('협의'), findsWidgets);
  });

  testWidgets('현재 free → 유료 일반 플랜 카드에 "선택" 버튼', (tester) async {
    await pump(tester, buildWidget());
    // free=사용중(check), single·family·house=선택(3), enterprise=문의
    expect(find.text('선택'), findsNWidgets(3));
  });

  testWidgets('정렬 — free 우선, 가격 오름차순, 협의(enterprise)는 맨 뒤', (tester) async {
    await pump(tester, buildWidget());
    // 카드는 _PlanCard(Card) 순서로 렌더된다. 라벨 텍스트의 화면상 y좌표로 순서 검증.
    double y(String label) =>
        tester.getTopLeft(find.text(label).last).dy;
    // free < single(13000)·family(9900) … 가격순: free→family(9900)→single(13000)→house(29000)→enterprise
    expect(y('무료'), lessThan(y('Family')));
    expect(y('Family'), lessThan(y('Single')));
    expect(y('Single'), lessThan(y('House')));
    expect(y('House'), lessThan(y('엔터프라이즈')));
  });

  testWidgets('토큰 사용량 % 표시 — 1200/200000 ≈ 1%', (tester) async {
    await pump(tester, buildWidget());
    expect(find.text('이번 달 사용량 1%'), findsOneWidget);
  });

  testWidgets('사용량 한도 근접 시 업그레이드 안내', (tester) async {
    final near = Map<String, dynamic>.from(fakeSub)
      ..['usage'] = {'tokens_used': 195000, 'token_limit': 200000};
    await pump(tester, buildWidget(sub: near));
    expect(find.textContaining('한도에 거의 도달'), findsOneWidget);
  });
}
