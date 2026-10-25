import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// 모바일/데스크톱용 실제 카메라 스캐너 (mobile_scanner).
const bool cameraSupported = true;

Widget buildScanner(BuildContext context, void Function(String raw) onCode) {
  return _CameraScanner(onCode: onCode);
}

class _CameraScanner extends StatefulWidget {
  const _CameraScanner({required this.onCode});

  final void Function(String raw) onCode;

  @override
  State<_CameraScanner> createState() => _CameraScannerState();
}

class _CameraScannerState extends State<_CameraScanner> {
  final MobileScannerController _controller = MobileScannerController();
  bool _handled = false; // 중복 콜백 방지 (한 번만 처리)

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw != null && raw.isNotEmpty) {
        _handled = true;
        widget.onCode(raw);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MobileScanner(controller: _controller, onDetect: _onDetect);
  }
}
