import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';

/// 앱 표시 언어 설정(BL-08).
///
/// 상태는 사용자가 명시적으로 고른 [Locale]이며, `null`이면 "시스템 기본"
/// (기기 로케일을 지원 언어 중에서 따름)을 의미한다. 선택값은
/// shared_preferences(`app_locale`)에 영속되어 재시작해도 유지된다.
///
/// MaterialApp.router의 `locale:`에 이 값을 그대로 넘기면, Flutter가
/// null일 때 기기 로케일 → supportedLocales 매칭 → 첫 항목(ko) 폴백 순으로
/// 해석한다. 따라서 회귀(기존 ko 동작)는 기본값 null로 보장된다.
class LocaleController extends Notifier<Locale?> {
  static const _prefsKey = 'app_locale';

  @override
  Locale? build() {
    // 비동기로 저장값을 읽어와 반영(초기 1프레임은 시스템 기본).
    _restore();
    return null;
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString(_prefsKey);
    final locale = _decode(code);
    if (locale != state) state = locale;
  }

  /// 언어를 설정한다. [locale]이 null이면 "시스템 기본"으로 되돌린다.
  /// 지원하지 않는 언어는 무시한다(방어).
  Future<void> setLocale(Locale? locale) async {
    if (locale != null && !_isSupported(locale)) return;
    state = locale;
    final prefs = await SharedPreferences.getInstance();
    if (locale == null) {
      await prefs.remove(_prefsKey);
    } else {
      await prefs.setString(_prefsKey, locale.languageCode);
    }
  }

  static bool _isSupported(Locale locale) => AppLocalizations.supportedLocales
      .any((l) => l.languageCode == locale.languageCode);

  static Locale? _decode(String? code) {
    if (code == null || code.isEmpty) return null;
    final locale = Locale(code);
    return _isSupported(locale) ? locale : null;
  }
}

/// 현재 선택된 언어(null = 시스템 기본). MaterialApp.router의 `locale:`에 전달.
final localeProvider =
    NotifierProvider<LocaleController, Locale?>(LocaleController.new);

/// 화면에서 `context.l10n.key`로 짧게 번역 문자열에 접근하기 위한 확장.
/// 위젯 트리에 AppLocalizations delegate가 있어야 한다(앱 루트에서 등록).
extension AppLocalizationsX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this)!;
}
