import 'package:flutter/material.dart';

import '../../core/i18n/locale_controller.dart';
import 'legal_content.dart';

/// 표시할 약관 종류.
enum LegalDoc { terms, privacy }

/// 약관 전문 화면(이용약관/개인정보처리방침 공용).
///
/// 마크다운 의존성 없이 한국어 원문을 스크롤 가능한 [SelectableText]로 렌더한다.
/// 영문/일문 전문은 후속 작업 — 현재 로케일이 한국어가 아니면 상단에 "번역 준비 중"
/// 안내 배너를 띄우고 한국어 원문을 그대로 보여준다.
/// 라우트: `/legal/terms`, `/legal/privacy`.
class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key, required this.doc});

  final LegalDoc doc;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = switch (doc) {
      LegalDoc.terms => l10n.legalTermsTitle,
      LegalDoc.privacy => l10n.legalPrivacyTitle,
    };
    final body = switch (doc) {
      LegalDoc.terms => LegalContent.termsOfService,
      LegalDoc.privacy => LegalContent.privacyPolicy,
    };
    // 약관 전문은 한국어 원문만 제공 — 다른 로케일에서는 번역 준비 중 안내.
    final isKorean = Localizations.localeOf(context).languageCode == 'ko';

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            if (!isKorean)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Card(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.translate, size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text(l10n.legalTranslationPending)),
                      ],
                    ),
                  ),
                ),
              ),
            SelectableText(
              body,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    height: 1.55,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
