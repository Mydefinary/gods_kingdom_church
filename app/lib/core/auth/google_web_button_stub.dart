// 비웹(모바일/데스크톱) 플랫폼용 stub.
// 모바일은 커스텀 버튼 + GoogleSignIn.authenticate()를 쓰므로 GIS 버튼이 필요 없다.
// 조건부 import 대상이며, kIsWeb 가드로 실제로는 호출되지 않는다.
import 'package:flutter/widgets.dart';

Widget buildGoogleWebButton() => const SizedBox.shrink();
