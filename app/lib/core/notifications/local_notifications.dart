import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 로컬 알림 래퍼(IMP-52). 수신 메시지가 도착했을 때 OS 알림을 띄운다.
///
/// flutter_local_notifications는 web 구현이 없으므로 모든 호출을 [kIsWeb]로
/// 가드한다. 데스크톱 등 플러그인 미지원 환경에서도 예외가 새지 않도록
/// 플랫폼 호출을 try/catch로 감싼다(no-op).
class LocalNotifications {
  LocalNotifications();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  static const _androidChannelId = 'chat';
  static const _androidChannelName = 'Chat';
  static const _androidChannelDesc = '새 채팅 메시지 알림';

  /// 앱 시작 시 1회 호출. Android/iOS 설정 초기화 + iOS 권한 요청.
  /// web/미지원 플랫폼에서는 조용히 no-op.
  Future<void> init() async {
    if (kIsWeb) return;
    if (_initialized) return;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const settings = InitializationSettings(
        android: android,
        iOS: darwin,
        macOS: darwin,
      );
      await _plugin.initialize(settings);

      // Android 13+ 런타임 알림 권한 요청(있을 때만).
      try {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } catch (_) {}
      _initialized = true;
    } catch (_) {
      // 초기화 실패 시 알림은 비활성화되지만 앱은 계속 동작.
      _initialized = false;
    }
  }

  /// 알림 표시. 초기화 전이면 먼저 init을 시도한다.
  Future<void> show({required String title, required String body}) async {
    if (kIsWeb) return;
    try {
      if (!_initialized) await init();
      if (!_initialized) return;
      const androidDetails = AndroidNotificationDetails(
        _androidChannelId,
        _androidChannelName,
        channelDescription: _androidChannelDesc,
        importance: Importance.high,
        priority: Priority.high,
      );
      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      const details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
      );
      // 메시지마다 새 알림이 쌓이도록 시간 기반 id 사용(31bit 범위로 클램프).
      final id = DateTime.now().millisecondsSinceEpoch % 2147483647;
      await _plugin.show(id, title, body, details);
    } catch (_) {
      // 표시 실패는 무시(권한 거부/미지원 등).
    }
  }
}

/// 싱글턴 제공자. 앱 시작 시 init() 1회, 수신 메시지마다 show() 호출.
final localNotificationsProvider =
    Provider<LocalNotifications>((ref) => LocalNotifications());
