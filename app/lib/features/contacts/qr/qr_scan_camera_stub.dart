import 'package:flutter/material.dart';

import '../../../core/i18n/locale_controller.dart';

/// 웹/카메라 미지원 플랫폼용 스텁. mobile_scanner를 import하지 않는다.
const bool cameraSupported = false;

Widget buildScanner(BuildContext context, void Function(String raw) onCode) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        context.l10n.qrCameraUnsupported,
        textAlign: TextAlign.center,
      ),
    ),
  );
}
