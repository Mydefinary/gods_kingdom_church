import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/theme/krds_theme.dart';

void main() {
  group('Krds.light()', () {
    late ThemeData theme;

    setUpAll(() {
      theme = Krds.light();
    });

    test('ThemeData 생성 — 예외 없음', () {
      expect(theme, isA<ThemeData>());
    });

    test('brightness 가 light', () {
      expect(theme.brightness, Brightness.light);
    });

    test('primary 색상 = #2563EB', () {
      expect(theme.colorScheme.primary, const Color(0xFF2563EB));
    });

    test('useMaterial3 = true', () {
      expect(theme.useMaterial3, true);
    });

    test('textTheme bodyMedium 폰트 패밀리 = Pretendard', () {
      // Flutter 3.44에서 ThemeData.fontFamily는 public getter가 없으므로
      // textTheme을 통해 간접 확인한다.
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Pretendard');
    });
  });

  group('Krds.dark()', () {
    late ThemeData theme;

    setUpAll(() {
      theme = Krds.dark();
    });

    test('ThemeData 생성 — 예외 없음', () {
      expect(theme, isA<ThemeData>());
    });

    test('brightness 가 dark', () {
      expect(theme.brightness, Brightness.dark);
    });

    test('primary 색상 = #2563EB (다크도 동일)', () {
      expect(theme.colorScheme.primary, const Color(0xFF2563EB));
    });

    test('useMaterial3 = true', () {
      expect(theme.useMaterial3, true);
    });
  });

  group('Krds 상수', () {
    test('rButton = 8.0', () {
      expect(Krds.rButton, 8.0);
    });

    test('rModal = 12.0', () {
      expect(Krds.rModal, 12.0);
    });

    test('text 색상 = #1E2124', () {
      expect(Krds.text, const Color(0xFF1E2124));
    });

    test('danger 색상 = #DE3412', () {
      expect(Krds.danger, const Color(0xFFDE3412));
    });
  });
}
