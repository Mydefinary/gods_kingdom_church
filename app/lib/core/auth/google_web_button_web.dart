// 웹 전용 구현 — google_sign_in_web의 renderButton()으로 공식 GIS 버튼을 렌더.
//
// google_sign_in 7.x는 웹에서 authenticate()를 지원하지 않는다(예외 발생).
// 대신 GIS가 그린 버튼을 사용자가 누르면 GoogleSignIn.instance.authenticationEvents
// 스트림으로 GoogleSignInAccount가 흘러오고, 거기서 idToken을 얻는다.
// (스트림 구독·idToken 추출은 PluginGoogleSignInService가 담당)
import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart' as web;

Widget buildGoogleWebButton() => web.renderButton();
