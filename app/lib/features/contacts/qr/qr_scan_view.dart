import 'package:flutter/material.dart';

// 조건부 import: 웹에서는 mobile_scanner를 아예 로드하지 않고 스텁(카메라 미지원)을 쓴다.
// 모바일/데스크톱에서는 실제 카메라 스캐너를 쓴다.
import 'qr_scan_camera_stub.dart'
    if (dart.library.io) 'qr_scan_camera_io.dart' as platform;

/// QR 스캔 카메라 뷰. 코드를 인식하면 [onCode]에 1회 콜백.
/// 웹에서는 카메라가 지원되지 않으므로 안내 위젯을 반환(상위에서 직접 입력 폴백 제공).
class QrScanView extends StatelessWidget {
  const QrScanView({super.key, required this.onCode});

  /// 스캔된 원문(딥링크 또는 토큰). 상위에서 토큰만 추출해 사용.
  final void Function(String raw) onCode;

  /// 이 플랫폼에서 카메라 스캔이 가능한지(웹=false).
  static bool get cameraSupported => platform.cameraSupported;

  @override
  Widget build(BuildContext context) =>
      platform.buildScanner(context, onCode);
}
