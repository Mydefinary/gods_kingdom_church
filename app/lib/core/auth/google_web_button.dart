// 웹에서만 실제 GIS(Google Identity Services) 버튼을 렌더한다.
// 조건부 import로 플랫폼별 구현을 선택:
//  - 비웹(모바일/데스크톱): google_web_button_stub.dart (placeholder, 절대 호출 안 됨)
//  - 웹: google_web_button_web.dart (google_sign_in_web의 renderButton)
//
// 모바일은 커스텀 버튼 + authenticate()를 쓰므로 이 위젯을 사용하지 않는다.
// (login_screen이 kIsWeb 분기에서만 buildGoogleWebButton을 호출)
import 'package:flutter/widgets.dart';

import 'google_web_button_stub.dart'
    if (dart.library.js_interop) 'google_web_button_web.dart' as impl;

/// 웹 전용 GIS 로그인 버튼 위젯을 만든다.
/// 비웹에서는 빈 위젯을 반환한다(호출되지 않도록 호출 측에서 kIsWeb 가드).
Widget buildGoogleWebButton() => impl.buildGoogleWebButton();
