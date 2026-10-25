import 'package:flutter/material.dart';
import 'package:church_app/l10n/app_localizations.dart';

/// 위젯 테스트용 — AppLocalizations delegate가 등록된 MaterialApp.
///
/// i18n(BL-08) 적용 후 화면들이 `context.l10n`을 사용하므로, 테스트에서
/// 평범한 `MaterialApp(home: ...)` 대신 이걸 쓰면 번역이 해석된다. 기본
/// 로케일은 ko(템플릿)라 기존 한국어 문자열 단언이 그대로 통과한다.
/// 다른 언어를 검증하려면 [locale]을 지정한다.
class L10nApp extends StatelessWidget {
  const L10nApp({super.key, required this.home, this.locale});

  final Widget home;
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      locale: locale ?? const Locale('ko'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );
  }
}
