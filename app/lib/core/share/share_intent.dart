import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_handler/share_handler.dart';
import 'package:uuid/uuid.dart';

import '../auth/auth_controller.dart';
import '../i18n/locale_controller.dart';
import '../../l10n/app_localizations.dart';

final shareIntentProvider = Provider<ShareIntentService>((ref) {
  final service = ShareIntentService(ref);
  ref.onDispose(service.stop);
  return service;
});

/// 모바일 공유 시트 수신: 다른 앱에서 공유한 텍스트/링크를 봇 방으로 전송.
///
/// 전송은 WS가 아닌 REST 폴백(`POST /conversations/{id}/messages`)을 쓴다 —
/// 공유 직후엔 WS 연결이 아직 없을 수 있다는 가정 (docs/protocol.md).
class ShareIntentService {
  ShareIntentService(this.ref);

  final Ref ref;
  StreamSubscription<SharedMedia>? _sub;
  bool _started = false;

  /// 공유 전송 결과 알림 (스낵바용).
  final StreamController<String> notices = StreamController.broadcast();

  /// 공유 서비스는 BuildContext가 없으므로, 사용자가 고른 언어(localeProvider,
  /// 없으면 기기 로케일)로 AppLocalizations를 직접 조회해 스낵바 문구를 만든다.
  AppLocalizations get _l10n {
    final selected = ref.read(localeProvider);
    final code = selected?.languageCode ??
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    final locale =
        const {'ko', 'en', 'ja'}.contains(code) ? Locale(code) : const Locale('ko');
    return lookupAppLocalizations(locale);
  }

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> start() async {
    if (!supported || _started) return;
    _started = true;
    final handler = ShareHandlerPlatform.instance;
    try {
      final initial = await handler.getInitialSharedMedia();
      if (initial != null) await _handle(initial);
      _sub = handler.sharedMediaStream.listen(_handle);
    } catch (e) {
      debugPrint('share intent init failed: $e');
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    await notices.close();
  }

  Future<void> _handle(SharedMedia media) async {
    final text = media.content?.trim();
    if (text == null || text.isEmpty) return;
    final api = ref.read(apiClientProvider);
    try {
      final convs = await api.get('/conversations');
      final bot = (convs['conversations'] as List)
          .cast<Map<String, dynamic>>()
          .where((c) => c['type'] == 'bot_dm')
          .firstOrNull;
      if (bot == null) {
        notices.add(_l10n.shareBotNotFound);
        return;
      }
      await api.post('/conversations/${bot['id']}/messages', {
        'client_msg_id': const Uuid().v4(),
        'content': {'type': 'text', 'text': text},
      });
      notices.add(_l10n.shareSent);
    } catch (e) {
      notices.add(_l10n.shareFailed('$e'));
    }
  }
}
