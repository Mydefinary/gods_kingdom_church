import 'package:flutter/material.dart';

import '../../../core/i18n/locale_controller.dart';
import '../../../core/models/models.dart';

typedef CardBuilder = Widget Function(BuildContext, BotCard, void Function(CardAction) onAction);

/// card_type → 렌더러. 계약 규칙: 모르는 card_type은 fallback_text로 렌더링.
class CardRegistry {
  static final Map<String, CardBuilder> _builders = {
    'link_summary': _rowsCard,
    'record_confirm': _rowsCard,
    // OCR 영수증 추출 확인 카드(서버 present_extraction_confirm) — record_confirm과
    // 동일하게 rows + 액션 버튼으로 렌더링(매핑 누락 시 fallback_text 평문으로 떨어짐).
    'present_extraction_confirm': _rowsCard,
    'record_answer': _rowsCard,
    'choice': _choiceCard,
    'family_tree_preview': _rowsCard,
  };

  static Widget build(BuildContext context, BotCard card, void Function(CardAction) onAction) {
    final builder = _builders[card.cardType];
    if (builder == null) {
      return Text(card.fallbackText.isNotEmpty
          ? card.fallbackText
          : context.l10n.cardUnsupported);
    }
    return builder(context, card, onAction);
  }

  static Widget _rowsCard(BuildContext context, BotCard card, void Function(CardAction) onAction) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (card.title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(card.title!, style: Theme.of(context).textTheme.titleSmall),
          ),
        for (final row in card.rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 88,
                  child: Text(row.label,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ),
                Expanded(child: Text(row.value)),
              ],
            ),
          ),
        if (card.body != null && card.body!.isNotEmpty) Text(card.body!),
        if (card.body == null && card.rows.isEmpty && card.fallbackText.isNotEmpty)
          Text(card.fallbackText),
        if (card.sourceUrl != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              card.sourceUrl!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (card.actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final a in card.actions)
                  OutlinedButton(onPressed: () => onAction(a), child: Text(a.label)),
              ],
            ),
          ),
      ],
    );
  }

  static Widget _choiceCard(BuildContext context, BotCard card, void Function(CardAction) onAction) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(card.title ?? card.fallbackText),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final a in card.actions)
              ActionChip(label: Text(a.label), onPressed: () => onAction(a)),
          ],
        ),
      ],
    );
  }
}
