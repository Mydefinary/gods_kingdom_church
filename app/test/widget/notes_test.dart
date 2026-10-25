import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/features/chat/notes_screen.dart';

import '../helpers/l10n_app.dart';

void main() {
  const bigScreen = Size(800, 1400);
  const testConvId = 'conv-test-1';

  final fakeNotes = [
    {
      'id': 'n1',
      'title': '미팅 요약',
      'content': '오늘 미팅에서 논의된 내용...',
      'updated_at': '2026-06-01T10:00:00.000Z',
    },
    {
      'id': 'n2',
      'title': '할 일 목록',
      'content': '1. 보고서 작성\n2. 이메일 답장',
      'updated_at': '2026-06-02T14:30:00.000Z',
    },
  ];

  Widget buildWidget({List<Map<String, dynamic>>? notes, String? title}) {
    return ProviderScope(
      overrides: [
        conversationNotesProvider(testConvId).overrideWith((_) async => notes ?? fakeNotes),
      ],
      child: L10nApp(
        home: NotesScreen(conversationId: testConvId, title: title),
      ),
    );
  }

  testWidgets('노트 제목 목록 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.text('미팅 요약'), findsOneWidget);
    expect(find.text('할 일 목록'), findsOneWidget);
  });

  testWidgets('빈 노트 → 안내 문구 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(notes: []));
    await tester.pumpAndSettle();

    expect(find.textContaining('아직 노트가 없어요'), findsOneWidget);
  });

  testWidgets('title 없으면 AppBar "비서 노트"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(notes: []));
    await tester.pumpAndSettle();

    expect(find.text('비서 노트'), findsOneWidget);
  });

  testWidgets('title 있으면 AppBar "제목 · 노트"', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget(notes: [], title: '세바스찬'));
    await tester.pumpAndSettle();

    expect(find.text('세바스찬 · 노트'), findsOneWidget);
  });

  testWidgets('ExpansionTile 렌더 — 노트 아이콘 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.sticky_note_2_outlined), findsNWidgets(2));
  });

  testWidgets('노트 날짜 표시 — updated_at 포맷', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(buildWidget());
    await tester.pumpAndSettle();

    // 2026-06-01T10:00:00.000Z → 로컬 변환 후 'yyyy-MM-dd HH:mm' 포맷
    expect(find.textContaining('2026-06-01'), findsAtLeastNWidgets(1));
  });
}
