import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 빌드 대상이 웹인지 — 라우팅·메뉴 노출 분기(ADR 0002, PRD 7.3)의 단일 출처.
///
/// - 웹(Flutter 웹 `app.<도메인>`): 비로그인에게 공개 메뉴 5개를 먼저 보여주고 로그인 버튼 제공.
///   메신저는 앱 전용(PRD Q18 확정 전까지)이라 웹에서는 탭·경로를 숨긴다.
/// - 네이티브 앱: 첫 화면은 로그인 게이트.
///
/// 위젯 테스트가 웹/앱 두 분기를 모두 검증할 수 있도록 provider로 노출한다.
final isWebProvider = Provider<bool>((_) => kIsWeb);
