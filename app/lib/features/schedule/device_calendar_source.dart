import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 기기 로컬 캘린더에서 읽어 온 일정 1건(읽기 전용 표시용).
/// 세바스찬 자체 events(Map)와 섞이지 않도록 별도 모델로 둔다.
class LocalCalendarEvent {
  const LocalCalendarEvent({
    required this.title,
    required this.start,
    this.end,
    this.allDay = false,
    this.location,
    this.calendarName,
  });

  /// 일정 제목(없으면 호출부에서 '(제목 없음)' 등으로 대체).
  final String title;

  /// 시작 시각(로컬). allDay면 자정 기준.
  final DateTime start;

  /// 종료 시각(로컬, 없을 수 있음).
  final DateTime? end;

  /// 종일 일정 여부.
  final bool allDay;

  /// 장소(있을 수 있음).
  final String? location;

  /// 출처 캘린더 이름(범례/구분 표시용, 있을 수 있음).
  final String? calendarName;
}

/// 권한 요청 결과.
enum CalendarPermissionResult {
  /// 허가됨 — 이벤트 조회 가능.
  granted,

  /// 거부됨 — 세바스찬 자체 일정만 표시(graceful).
  denied,

  /// 플랫폼 미지원(웹 등) — 토글 자체를 숨긴다.
  unsupported,
}

/// 기기 캘린더 접근 추상화. 실제 구현은 플랫폼 채널(device_calendar)을
/// 쓰지만, 테스트에서는 Fake를 주입해 권한·이벤트 흐름을 검증한다.
abstract class DeviceCalendarSource {
  /// 이 플랫폼에서 기기 캘린더를 지원하는가(웹=false).
  bool get isSupported;

  /// 이미 권한이 있는지(요청 없이 조용히 확인).
  Future<bool> hasPermission();

  /// 권한 요청(런타임). 미지원 플랫폼이면 unsupported.
  Future<CalendarPermissionResult> requestPermission();

  /// [start]~[end] 구간의 로컬 캘린더 이벤트. 권한 없으면 빈 목록.
  Future<List<LocalCalendarEvent>> fetchEvents({
    required DateTime start,
    required DateTime end,
  });
}

/// device_calendar 플러그인 기반 실제 구현. 웹에서는 isSupported=false라
/// 어떤 메서드도 플랫폼 채널을 건드리지 않는다.
class DeviceCalendarPluginSource implements DeviceCalendarSource {
  DeviceCalendarPluginSource([DeviceCalendarPlugin? plugin])
      : _plugin = plugin ?? DeviceCalendarPlugin();

  final DeviceCalendarPlugin _plugin;

  @override
  bool get isSupported => !kIsWeb;

  @override
  Future<bool> hasPermission() async {
    if (!isSupported) return false;
    try {
      final res = await _plugin.hasPermissions();
      return res.isSuccess && res.data == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<CalendarPermissionResult> requestPermission() async {
    if (!isSupported) return CalendarPermissionResult.unsupported;
    try {
      var res = await _plugin.hasPermissions();
      if (!(res.isSuccess && res.data == true)) {
        res = await _plugin.requestPermissions();
      }
      return (res.isSuccess && res.data == true)
          ? CalendarPermissionResult.granted
          : CalendarPermissionResult.denied;
    } catch (_) {
      return CalendarPermissionResult.denied;
    }
  }

  @override
  Future<List<LocalCalendarEvent>> fetchEvents({
    required DateTime start,
    required DateTime end,
  }) async {
    if (!await hasPermission()) return const [];
    try {
      final calsRes = await _plugin.retrieveCalendars();
      if (!calsRes.isSuccess || calsRes.data == null) return const [];
      final out = <LocalCalendarEvent>[];
      for (final cal in calsRes.data!) {
        final id = cal.id;
        if (id == null) continue;
        final evRes = await _plugin.retrieveEvents(
          id,
          RetrieveEventsParams(startDate: start, endDate: end),
        );
        if (!evRes.isSuccess || evRes.data == null) continue;
        for (final e in evRes.data!) {
          final s = e.start;
          if (s == null) continue;
          out.add(LocalCalendarEvent(
            // 제목이 없으면 빈 문자열로 두고, 표시 시점에 l10n으로 대체한다
            // (데이터 소스에는 BuildContext가 없어 여기서 로케일 문구를 만들 수 없음).
            title: (e.title?.trim().isNotEmpty ?? false) ? e.title!.trim() : '',
            start: s.toLocal(),
            end: e.end?.toLocal(),
            allDay: e.allDay ?? false,
            location: e.location,
            calendarName: cal.name,
          ));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}

/// 주입 가능한 단일 진입점. 테스트/웹에서는 override로 Fake/미지원을 넣는다.
final deviceCalendarSourceProvider = Provider<DeviceCalendarSource>(
  (ref) => DeviceCalendarPluginSource(),
);
