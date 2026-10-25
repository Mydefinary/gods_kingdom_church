import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../l10n/app_localizations.dart';
import '../billing/billing_screen.dart';

/// 비서 마켓 (BL-13) — 카탈로그를 둘러보고 "내 비서로 추가/제거(활성/비활성)"한다.
///
/// 서버 `GET /me/assistants`는 published 템플릿 + 내 active 상태를 함께 준다.
/// 추가는 `POST /me/assistants {template_key}`, 제거는 `DELETE /me/assistants/{key}`.
/// 메인 비서는 항상 활성이라 토글이 잠겨 있다. required_plan 미달이면 서버가 403.
final myAssistantsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/me/assistants');
  return [
    for (final a in res['assistants'] as List) (a as Map).cast<String, dynamic>()
  ];
});

/// 요금제 key → 표시 라벨(번역). 미지정 key는 원본 key를 폴백으로 반환.
String _planLabel(AppLocalizations l10n, String plan) {
  switch (plan) {
    case 'free':
      return l10n.planFree;
    case 'basic':
      return l10n.planBasic;
    case 'family':
      return l10n.planFamily;
    case 'pro':
      return l10n.planPro;
    case 'work':
      return l10n.planWork;
    case 'enterprise':
      return l10n.planEnterprise;
    default:
      return plan;
  }
}

/// 카테고리 key → 표시 라벨(번역). 미지정 key는 원본 key를 폴백으로 반환.
String _categoryLabel(AppLocalizations l10n, String category) {
  switch (category) {
    case 'general':
      return l10n.categoryGeneral;
    case 'family':
      return l10n.categoryFamily;
    case 'health':
      return l10n.categoryHealth;
    case 'productivity':
      return l10n.categoryProductivity;
    case 'finance':
      return l10n.categoryFinance;
    default:
      return category;
  }
}

class AssistantMarketScreen extends ConsumerWidget {
  const AssistantMarketScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assistants = ref.watch(myAssistantsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.assistantMarketTitle)),
      body: assistants.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(context.l10n.assistantMarketLoadFailed('$e'), textAlign: TextAlign.center)),
        data: (list) {
          final active = [for (final a in list) if (a['active'] == true) a];
          final inactive = [for (final a in list) if (a['active'] != true) a];
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                child: Text(
                  context.l10n.assistantMarketIntro,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              _SectionHeader(
                  title: context.l10n.assistantMarketActiveSection,
                  count: active.length),
              for (final a in active) _MarketTile(assistant: a),
              if (inactive.isNotEmpty) ...[
                const SizedBox(height: 12),
                _SectionHeader(
                    title: context.l10n.assistantMarketAddSection,
                    count: inactive.length),
                for (final a in inactive) _MarketTile(assistant: a),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
      child: Text(context.l10n.assistantMarketSectionTitle(title, count),
          style: Theme.of(context).textTheme.titleSmall),
    );
  }
}

class _MarketTile extends ConsumerStatefulWidget {
  const _MarketTile({required this.assistant});
  final Map<String, dynamic> assistant;

  @override
  ConsumerState<_MarketTile> createState() => _MarketTileState();
}

class _MarketTileState extends ConsumerState<_MarketTile> {
  bool _busy = false;

  Future<void> _toggle(bool add) async {
    final a = widget.assistant;
    final key = a['key'] as String;
    setState(() => _busy = true);
    try {
      final api = ref.read(apiClientProvider);
      if (add) {
        await api.post('/me/assistants', {'template_key': key});
      } else {
        await api.delete('/me/assistants/$key');
      }
      ref.invalidate(myAssistantsProvider);
    } catch (e) {
      if (mounted) {
        // 403(요금제 미달·비서 수 상한)은 서버 메시지를 보여주고 업그레이드로 유도(BL-14).
        final gated = e is ApiException && e.status == 403;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_friendlyError(context, e, add)),
            action: gated
                ? SnackBarAction(
                    label: context.l10n.assistantMarketUpgrade,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const BillingScreen()),
                    ),
                  )
                : null,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendlyError(BuildContext context, Object e, bool add) {
    if (e is ApiException) {
      // 서버 detail(요금제 안내·비서 수 상한 안내)을 그대로 전달.
      try {
        final body = jsonDecode(e.message);
        final detail = (body is Map) ? body['detail'] : null;
        if (detail is String && detail.isNotEmpty) return detail;
      } catch (_) {}
      if (e.status == 403) return context.l10n.assistantMarketUpgradeNeeded;
    }
    return add
        ? context.l10n.assistantMarketAddFailed('$e')
        : context.l10n.assistantMarketRemoveFailed('$e');
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.assistant;
    final isMain = a['is_main'] == true;
    final active = a['active'] == true;
    final plan = (a['required_plan'] as String?) ?? 'free';
    final category = (a['category'] as String?) ?? 'general';
    final scheme = Theme.of(context).colorScheme;

    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor:
              isMain ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          child: Text(a['emoji'] as String? ?? '🤖',
              style: const TextStyle(fontSize: 20)),
        ),
        title: Row(children: [
          Flexible(
              child: Text(a['name'] as String? ?? context.l10n.assistantFallbackName,
                  overflow: TextOverflow.ellipsis)),
          if (isMain)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child:
                  Text(context.l10n.assistantMainBadge, style: Theme.of(context).textTheme.labelSmall),
            ),
        ]),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(a['description'] as String? ?? ''),
            const SizedBox(height: 4),
            Wrap(spacing: 6, children: [
              _Badge(label: _categoryLabel(context.l10n, category)),
              if (plan != 'free')
                _Badge(
                    label: _planLabel(context.l10n, plan), emphasize: true),
            ]),
          ],
        ),
        isThreeLine: true,
        trailing: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : isMain
                ? const Icon(Icons.lock_outline, size: 18)
                : active
                    ? OutlinedButton(
                        onPressed: () => _toggle(false),
                        child: Text(context.l10n.assistantMarketRemove),
                      )
                    : FilledButton(
                        onPressed: () => _toggle(true),
                        child: Text(context.l10n.assistantMarketAdd),
                      ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, this.emphasize = false});
  final String label;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: emphasize ? scheme.tertiaryContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: emphasize ? scheme.onTertiaryContainer : null,
            ),
      ),
    );
  }
}
