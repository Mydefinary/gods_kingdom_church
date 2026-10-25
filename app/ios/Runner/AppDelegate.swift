import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 로컬 알림(flutter_local_notifications)이 앱이 포그라운드일 때도 배너로
    // 표시되도록 UNUserNotificationCenter delegate를 앱 델리게이트로 지정한다.
    // FlutterAppDelegate가 이미 UNUserNotificationCenterDelegate를 구현하므로
    // 별도 콜백 구현 없이 delegate 지정만으로 동작한다.
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
