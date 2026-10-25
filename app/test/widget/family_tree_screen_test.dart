// ──────────────────────────────────────────────
// family_tree_screen_test.dart
//
// 네이티브 트리(Stack + CustomPaint + InteractiveViewer) 위젯 테스트.
// graphview를 제거했으므로 풀 렌더가 가능하다.
//
// 검증:
//  - 카드 렌더: 이름/본인 강조((나) 표기)
//  - 성별 도형: 남=정사각형, 여=원 (색이 아닌 형태로 구분), 흰 배경+검은 테두리
//  - 본인 강조: 굵은/강조색 테두리
//  - 양가 부모 케이스: 배우자 부모(이남승)와 본인 부모(김홍재·강정화)가 모두 표시
//  - 음/양력 생일 표기: 음력 (-), 양력 (+)
//  - 편집 시트: 카드 탭 → 관계 편집 항목(배우자/자녀/형제/부모 추가 등) 표시
// ──────────────────────────────────────────────
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/features/records/family_tree_screen.dart';
import 'package:church_app/features/records/records_providers.dart';
import 'package:church_app/l10n/app_localizations.dart';

import '../helpers/fake_api_client.dart';

const _cardSelfStroke = Color(0xFF1565C0); // 본인 강조 테두리색

final _members6 = [
  {'id': 'p1', 'name': '김홍재', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'p2', 'name': '강정화', 'gender': 'F', 'birth_date': '1963-05-20',
    'birth_calendar': 'lunar', 'is_self': false, 'photo_url': null},
  {'id': 'p3', 'name': '이남승', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'c1', 'name': '호야', 'gender': 'M', 'birth_date': '1990-03-15',
    'birth_calendar': 'solar', 'is_self': true, 'photo_url': null},
  {'id': 'c2', 'name': '이선경', 'gender': 'F', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
  {'id': 'c3', 'name': '김호수', 'gender': 'M', 'birth_date': null,
    'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
];
final _parentRels6 = [
  {'parent_id': 'p1', 'child_id': 'c1'},
  {'parent_id': 'p2', 'child_id': 'c1'},
  {'parent_id': 'p1', 'child_id': 'c3'},
  {'parent_id': 'p2', 'child_id': 'c3'},
  {'parent_id': 'p3', 'child_id': 'c2'},
];
final _spouseRels6 = [
  {'a_id': 'p1', 'b_id': 'p2'},
  {'a_id': 'c1', 'b_id': 'c2'},
];

Widget _buildScreen(Map<String, dynamic> tree) {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(FakeApiClient()),
      familyTreeProvider.overrideWith((_) async => tree),
      upcomingBirthdaysProvider.overrideWith((_) async => []),
    ],
    child: MaterialApp(
      theme: Krds.light(),
      locale: const Locale('ko'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const FamilyTreeScreen(),
    ),
  );
}

Map<String, dynamic> get _tree6 => {
      'members': _members6,
      'parent_relations': _parentRels6,
      'spouse_relations': _spouseRels6,
    };

void main() {
  testWidgets('빈 멤버 → EmptyFamily 표시', (tester) async {
    await tester.pumpWidget(_buildScreen({
      'members': [],
      'parent_relations': [],
      'spouse_relations': [],
    }));
    await tester.pumpAndSettle();
    expect(find.textContaining('등록된 가족이 없어요'), findsOneWidget);
  });

  testWidgets('카드 렌더: 모든 인물 이름 표시 + 본인은 (나) 표기', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen(_tree6));
    await tester.pumpAndSettle();

    expect(find.text('김홍재'), findsOneWidget);
    expect(find.text('강정화'), findsOneWidget);
    expect(find.text('이남승'), findsOneWidget); // 양가(처가) 부모
    expect(find.text('이선경'), findsOneWidget);
    expect(find.text('김호수'), findsOneWidget);
    // 본인 호야는 "(나)" 표기.
    expect(find.text('호야 (나)'), findsOneWidget);
  });

  testWidgets('양가 부모 케이스: 본인 부모와 배우자 부모가 모두 표시', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen(_tree6));
    await tester.pumpAndSettle();

    // 본인 부모 김홍재·강정화 + 배우자 부모 이남승 모두 별개로 존재.
    expect(find.text('김홍재'), findsOneWidget);
    expect(find.text('강정화'), findsOneWidget);
    expect(find.text('이남승'), findsOneWidget);
  });

  testWidgets('성별 도형: 남=정사각형, 여=원 (색 아닌 형태로 구분)', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen({
      'members': [
        {'id': 'm', 'name': '남자', 'gender': 'M', 'birth_date': null,
          'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
        {'id': 'f', 'name': '여자', 'gender': 'F', 'birth_date': null,
          'birth_calendar': 'solar', 'is_self': false, 'photo_url': null},
      ],
      'parent_relations': [],
      'spouse_relations': [],
    }));
    await tester.pumpAndSettle();

    // 도형 카드들의 BoxDecoration: 흰 배경 + 테두리.
    final decos = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.border != null) // 도형(테두리 있음)만
        .toList();

    // 흰 배경.
    expect(decos.every((d) => d.color == const Color(0xFFFFFFFF)), isTrue,
        reason: '도형 배경은 흰색');
    // 색이 아닌 형태로 구분: 원(circle) 1개 + 사각(rectangle) 1개 이상.
    final hasCircle = decos.any((d) => d.shape == BoxShape.circle);
    final hasRect = decos.any((d) =>
        d.shape == BoxShape.rectangle && d.borderRadius == BorderRadius.zero);
    expect(hasCircle, isTrue, reason: '여성 = 원 도형');
    expect(hasRect, isTrue, reason: '남성 = 정사각형 도형');
  });

  testWidgets('본인 카드는 굵은 강조색 테두리', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen(_tree6));
    await tester.pumpAndSettle();

    // 본인(호야=M) 도형: 강조색(_cardSelfStroke) 테두리를 가진 도형이 정확히 존재.
    final selfDecos = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) =>
            d.border is Border &&
            (d.border as Border).top.color == _cardSelfStroke)
        .toList();
    expect(selfDecos.isNotEmpty, isTrue,
        reason: '본인 카드에 강조색 테두리가 있어야 함');
    // 강조 테두리는 일반(2.0)보다 굵다(3.0).
    expect(
        selfDecos.any((d) => (d.border as Border).top.width >= 3.0), isTrue,
        reason: '본인 테두리는 굵어야 함');
  });

  testWidgets('음/양력 표기: 음력 (-), 양력 (+)', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen(_tree6));
    await tester.pumpAndSettle();

    // 호야: 1990-03-15 양력 → (+)
    expect(find.text('1990-03-15(+)'), findsOneWidget);
    // 강정화: 1963-05-20 음력 → (-)
    expect(find.text('1963-05-20(-)'), findsOneWidget);
  });

  testWidgets('이름·생일 텍스트가 도형(_GenderShape) 내부에 표시', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen(_tree6));
    await tester.pumpAndSettle();

    // 본인 카드의 도형 컨테이너(강조색 테두리) 하위에 이름·생일 텍스트가 있어야 함.
    // 도형 내부에 텍스트가 들어갔으므로, 이름 Text의 조상에 흰 배경+테두리
    // BoxDecoration Container가 존재한다.
    final nameFinder = find.text('호야 (나)');
    expect(nameFinder, findsOneWidget);

    final ancestorShape = find.ancestor(
      of: nameFinder,
      matching: find.byWidgetPredicate((w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == const Color(0xFFFFFFFF) &&
          (w.decoration as BoxDecoration).border != null),
    );
    expect(ancestorShape, findsOneWidget,
        reason: '이름 텍스트는 도형(흰 배경+테두리 Container) 내부에 있어야 함');

    // 생일도 도형 내부에 (호야: 1990-03-15 양력).
    final birthFinder = find.text('1990-03-15(+)');
    expect(birthFinder, findsOneWidget);
    expect(
      find.ancestor(
        of: birthFinder,
        matching: find.byWidgetPredicate((w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).border != null),
      ),
      findsOneWidget,
      reason: '생일 텍스트도 도형 내부에 있어야 함',
    );
  });

  testWidgets('카드 탭 → 편집 시트에 관계 편집 항목 표시', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildScreen(_tree6));
    await tester.pumpAndSettle();

    await tester.tap(find.text('호야 (나)'));
    await tester.pumpAndSettle();

    expect(find.text('배우자 추가'), findsOneWidget);
    expect(find.text('자녀 추가'), findsOneWidget);
    expect(find.text('형제 추가'), findsOneWidget);
    expect(find.text('부모 추가'), findsOneWidget);
    expect(find.text('사진 변경'), findsOneWidget);
    expect(find.text('정보 수정'), findsOneWidget);
    expect(find.text('삭제'), findsOneWidget);
  });
}
