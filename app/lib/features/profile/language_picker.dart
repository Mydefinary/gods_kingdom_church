import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/locale_controller.dart';

/// 표시 언어 선택 시트(BL-08).
///
/// 옵션: 시스템 기본(null) / 한국어 / English / 日本語. 선택 즉시
/// [localeProvider]에 반영되고 shared_preferences에 영속된다(앱 재시작에도 유지).
/// 변경은 MaterialApp.router의 `locale:`로 전파되어 화면이 곧바로 다시 그려진다.
Future<void> showLanguagePicker(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (_) => const _LanguageSheet(),
  );
}

class _LanguageSheet extends ConsumerWidget {
  const _LanguageSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(localeProvider);

    Widget tile(String label, Locale? value) {
      // 시스템 기본은 value=null, 그 외는 languageCode로 비교.
      final selected = value == null
          ? current == null
          : current?.languageCode == value.languageCode;
      return ListTile(
        title: Text(label),
        selected: selected,
        trailing: selected
            ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
            : null,
        onTap: () {
          ref.read(localeProvider.notifier).setLocale(value);
          Navigator.of(context).pop();
        },
      );
    }

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.commonLanguage,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          tile(l10n.languageSystem, null),
          tile(l10n.languageKorean, const Locale('ko')),
          tile(l10n.languageEnglish, const Locale('en')),
          tile(l10n.languageJapanese, const Locale('ja')),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
