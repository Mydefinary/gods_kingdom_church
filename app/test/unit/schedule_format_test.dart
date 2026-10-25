import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/features/schedule/schedule_providers.dart';

void main() {
  group('formatLocalDateTime', () {
    test('null 입력 → 빈 문자열', () {
      expect(formatLocalDateTime(null), '');
    });

    test('오늘 날짜 ISO → HH:mm 형식', () {
      final now = DateTime.now();
      // 오늘 09:05를 UTC ISO로 변환
      final local = DateTime(now.year, now.month, now.day, 9, 5);
      final utcIso = local.toUtc().toIso8601String();
      final result = formatLocalDateTime(utcIso);
      expect(result, '09:05');
    });

    test('오늘 자정 → 00:00', () {
      final now = DateTime.now();
      final local = DateTime(now.year, now.month, now.day, 0, 0);
      final utcIso = local.toUtc().toIso8601String();
      final result = formatLocalDateTime(utcIso);
      expect(result, '00:00');
    });

    test('오늘 날짜 ISO + dateOnly:true → M월 d일 형식', () {
      final now = DateTime.now();
      final local = DateTime(now.year, now.month, now.day, 10, 0);
      final utcIso = local.toUtc().toIso8601String();
      final result = formatLocalDateTime(utcIso, dateOnly: true);
      expect(result, '${now.month}월 ${now.day}일');
    });

    test('과거 날짜 → M월 d일 HH:mm 형식', () {
      // 2024-03-15 14:30 로컬 (오늘이 아님을 보장하기 위해 먼 과거 사용)
      final past = DateTime(2024, 3, 15, 14, 30);
      final utcIso = past.toUtc().toIso8601String();
      final result = formatLocalDateTime(utcIso);
      // 로컬 변환 후 포맷 확인
      final local = past.toLocal();
      expect(result, '${local.month}월 ${local.day}일 ${local.hour.toString().padLeft(2,'0')}:${local.minute.toString().padLeft(2,'0')}');
    });

    test('미래 날짜 + dateOnly:true → M월 d일', () {
      final future = DateTime(2030, 12, 1, 8, 0);
      final utcIso = future.toUtc().toIso8601String();
      final local = future.toLocal();
      final result = formatLocalDateTime(utcIso, dateOnly: true);
      expect(result, '${local.month}월 ${local.day}일');
    });
  });

  group('isToday', () {
    test('null → false', () {
      expect(isToday(null), false);
    });

    test('오늘 날짜 ISO → true', () {
      final now = DateTime.now();
      final local = DateTime(now.year, now.month, now.day, 12, 0);
      final utcIso = local.toUtc().toIso8601String();
      expect(isToday(utcIso), true);
    });

    test('어제 날짜 → false', () {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final local = DateTime(yesterday.year, yesterday.month, yesterday.day, 12, 0);
      final utcIso = local.toUtc().toIso8601String();
      expect(isToday(utcIso), false);
    });

    test('내일 날짜 → false', () {
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final local = DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 12, 0);
      final utcIso = local.toUtc().toIso8601String();
      expect(isToday(utcIso), false);
    });
  });
}
