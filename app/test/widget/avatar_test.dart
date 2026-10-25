import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';
import 'package:church_app/core/widgets/avatar.dart';

void main() {
  const bigScreen = Size(800, 1400);

  testWidgets('Avatar — 이름 이니셜 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: Krds.light(),
        home: const Scaffold(
          body: Center(child: Avatar(name: '가나다')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 한글 첫 글자 '가' 가 이니셜로 표시돼야 함
    expect(find.text('가'), findsOneWidget);
    // isBot=false 이므로 assistant 아이콘이 없어야 함
    expect(find.byIcon(Icons.assistant), findsNothing);
  });

  testWidgets('Avatar — 영문 이니셜 대문자', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: Krds.light(),
        home: const Scaffold(
          body: Center(child: Avatar(name: 'alice')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('Avatar — 빈 이름 → ? 표시', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: Krds.light(),
        home: const Scaffold(
          body: Center(child: Avatar(name: '')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('?'), findsOneWidget);
  });

  testWidgets('Avatar — isBot=true → Icons.assistant 아이콘', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: Krds.light(),
        home: const Scaffold(
          body: Center(child: Avatar(name: '세바스찬', isBot: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.assistant), findsOneWidget);
    // 텍스트 이니셜은 없어야 함
    expect(find.text('세'), findsNothing);
  });

  testWidgets('Avatar — 같은 이름은 같은 색상 (결정적)', (tester) async {
    tester.view.physicalSize = bigScreen;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // CircleAvatar 두 개가 렌더링될 때 backgroundColor 가 동일한지 확인
    await tester.pumpWidget(
      MaterialApp(
        theme: Krds.light(),
        home: const Scaffold(
          body: Column(children: [
            Avatar(name: '홍길동'),
            Avatar(name: '홍길동'),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final avatars = tester.widgetList<CircleAvatar>(find.byType(CircleAvatar)).toList();
    expect(avatars.length, 2);
    expect(avatars[0].backgroundColor, avatars[1].backgroundColor);
  });
}
