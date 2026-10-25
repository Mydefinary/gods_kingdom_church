import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/assistants/assistant_directory_screen.dart';
import '../auth/auth_controller.dart';

/// WS `user.updated` 수신 시 본인 계정 관련 캐시를 무효화해, 한 기기에서 바꾼
/// 프로필/사진/비서설정/홈레이아웃을 **다른 기기(앱↔웹)에서 실시간 반영**한다.
///
/// 채팅 메시지처럼 WS로 푸시되지 않던 항목을 위해 서버가 보내는 신호
/// (`payload.scope`: profile | photo | assistant | home_layout)를 받아 처리.
/// RootNav에서 watch하여 로그인 동안 활성 유지한다.
final accountSyncProvider = Provider<void>((ref) {
  final sub = ref.watch(wsClientProvider).events.listen((evt) {
    if (evt['type'] != 'user.updated') return;
    final scope = (evt['payload'] as Map?)?['scope'] as String?;
    // 프로필·홈레이아웃은 /me 응답에 포함 → meProvider 갱신.
    ref.invalidate(meProvider);
    // 사진은 경로(path) 기준 캐시라 전체 무효화(본인·비서 아바타 모두 재요청).
    ref.invalidate(userPhotoProvider);
    if (scope == 'assistant') {
      ref.invalidate(assistantsProvider);
    }
  });
  ref.onDispose(sub.cancel);
});
