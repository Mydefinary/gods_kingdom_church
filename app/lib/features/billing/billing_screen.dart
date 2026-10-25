import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../assistants/assistant_directory_screen.dart';

/// 요금제·구독 (BL-14) — 서버가 내려주는 모든 요금제 비교표(Free/Single/Family/Clan/House …)
/// + 현재 구독·사용량. 명칭·가격·구성은 서버 `label`/`price_krw`가 단일 출처이며 화면은 이를
/// 그대로 렌더한다(하드코딩 라벨 없음). 비서 수·커스터마이징·사용량·가격을 단계별로 비교하고,
/// 게이팅 도달 시 업그레이드를 유도한다. 실결제 PG는 추후(현재 즉시 활성 모킹).
final plansProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/billing/plans');
  return [for (final p in res['plans'] as List) (p as Map).cast<String, dynamic>()];
});

final subscriptionProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/billing/subscription');
});

/// 서버가 내려주는 모든 요금제를 노출 순서대로 정렬한다.
/// - 서버 정렬 필드(`order`/`sort`/`sort_order`)가 있으면 그 값 오름차순.
/// - 없으면 free를 맨 앞에 두고 price_krw 오름차순(가격 0인 협의 플랜은 뒤로).
/// 하드코딩 화이트리스트를 두지 않아 신규 플랜(Single 등)·새 명칭(family/clan/house)도
/// 서버가 내려주는 즉시 자동 노출된다.
List<Map<String, dynamic>> _orderedPlans(List<Map<String, dynamic>> plans) {
  num? sortKey(Map<String, dynamic> p) {
    for (final f in const ['order', 'sort', 'sort_order']) {
      final v = p[f];
      if (v is num) return v;
    }
    return null;
  }

  final hasServerOrder = plans.any((p) => sortKey(p) != null);
  final list = [...plans];
  if (hasServerOrder) {
    list.sort((a, b) {
      final ak = sortKey(a) ?? double.infinity;
      final bk = sortKey(b) ?? double.infinity;
      return ak.compareTo(bk);
    });
    return list;
  }
  // 가격순: free 우선 → 협의(가격 0·enterprise류)는 맨 뒤 → 나머지는 price_krw 오름차순.
  int rank(Map<String, dynamic> p) {
    if (p['key'] == 'free') return -1;
    final price = (p['price_krw'] is num) ? (p['price_krw'] as num) : 0;
    if (price <= 0) return 1; // 협의/문의 플랜은 뒤로.
    return 0;
  }

  list.sort((a, b) {
    final ra = rank(a), rb = rank(b);
    if (ra != rb) return ra.compareTo(rb);
    final pa = (a['price_krw'] is num) ? (a['price_krw'] as num) : 0;
    final pb = (b['price_krw'] is num) ? (b['price_krw'] as num) : 0;
    return pa.compareTo(pb);
  });
  return list;
}

class BillingScreen extends ConsumerWidget {
  const BillingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(plansProvider);
    final sub = ref.watch(subscriptionProvider);

    Future<void> refresh() async {
      // invalidate만 하면 autoDispose FutureProvider가 (특히 다이얼로그/스낵바로
      // 위젯 트리가 잠시 안 보이는 웹 상황에서) 재요청을 미루어 변경이 화면에 안 떠
      // "변경 안 됨"처럼 보인다. ref.refresh(...future)로 강제 재조회 후 await하여
      // 새 구독/플랜/프로필을 확정 반영한다(병렬로 대기).
      await Future.wait([
        ref.refresh(subscriptionProvider.future),
        ref.refresh(plansProvider.future),
        ref.refresh(meProvider.future),
        ref.refresh(assistantsProvider.future),
      ]);
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.billingTitle)),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            sub.when(
              loading: () => const SizedBox.shrink(),
              error: (e, _) => const SizedBox.shrink(),
              data: (s) => _CurrentCard(sub: s),
            ),
            const SizedBox(height: 12),
            Text(context.l10n.billingCompareTitle,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            plans.when(
              loading: () => const Center(child: Padding(
                  padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
              error: (e, _) => Text(context.l10n.billingPlansLoadFailed('$e')),
              data: (list) {
                // 서버가 내려주는 모든 요금제를 정렬 순서대로 노출(화이트리스트 없음).
                final tiers = _orderedPlans(list);
                final currentCanonical =
                    (sub.asData?.value['canonical_plan'] as String?) ??
                        (sub.asData?.value['plan'] as String?) ??
                        'free';
                return Column(children: [
                  _ComparisonTable(tiers: tiers, currentKey: currentCanonical),
                  const SizedBox(height: 12),
                  for (final p in tiers)
                    _PlanCard(
                      plan: p,
                      current: p['key'] == currentCanonical,
                      onSelect: () => _select(context, ref, p, refresh),
                    ),
                ]);
              },
            ),
            const SizedBox(height: 12),
            Text(
              context.l10n.billingPgNotice,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _select(BuildContext context, WidgetRef ref,
      Map<String, dynamic> plan, Future<void> Function() refresh) async {
    final key = plan['key'] as String;
    final isFree = key == 'free';
    final isEnterprise = key == 'enterprise';
    if (isEnterprise) {
      // 엔터프라이즈는 연 계약·협의 — 즉시 전환 대신 안내만.
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.billingEnterpriseNotice)));
      }
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.billingChangeTo('${plan['label']}')),
        content: Text(isFree
            ? context.l10n.billingDowngradeConfirm
            : context.l10n.billingSubscribeConfirm(
                '${plan['label']}', _won(ctx, plan['price_krw']))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.l10n.commonCancel)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.l10n.commonConfirm)),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;
    // 메신저·라벨·에러색을 async gap 이전에 캡처한다. 다이얼로그 pop 이후 context로
    // ScaffoldMessenger.of를 다시 조회하면 web에서 "deactivated widget's ancestor"
    // 류로 스낵바가 안 뜰 수 있다(변경은 됐는데 피드백 누락 → "변경 안 됨"처럼 보임).
    final messenger = ScaffoldMessenger.of(context);
    final changedMsg = context.l10n.billingChanged('${plan['label']}');
    String failMsg(Object e) => context.l10n.billingChangeFailed('$e');
    final errorColor = Theme.of(context).colorScheme.error;
    try {
      if (isFree) {
        await ref.read(apiClientProvider).post('/billing/cancel', {});
      } else {
        await ref.read(apiClientProvider).post('/billing/subscribe', {'plan': key});
      }
      await refresh();
      messenger.showSnackBar(SnackBar(content: Text(changedMsg)));
    } catch (e) {
      // 에러를 사용자가 놓치지 않도록 색상·노출시간을 강화한다.
      messenger.showSnackBar(SnackBar(
        content: Text(failMsg(e)),
        backgroundColor: errorColor,
        duration: const Duration(seconds: 6),
      ));
    }
  }
}

String _won(BuildContext context, Object? v) {
  final n = (v is num) ? v.toInt() : 0;
  if (n == 0) return context.l10n.planFree;
  return '${n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')}${context.l10n.billingWonUnit}';
}

String _gradeLabel(BuildContext context, String? g) => g == 'senior'
    ? context.l10n.billingGradeSenior
    : g == 'junior'
        ? context.l10n.billingGradeJunior
        : (g ?? '-');

String _assistantsLabel(BuildContext context, Object? v) =>
    v == null ? context.l10n.billingUnlimited : context.l10n.billingCountUnit('$v');

/// 상대 제공량 배수 라벨(클로드식). 서버 `token_multiplier`(int): 0이면 "-", 그 외엔 "x{n}".
String _multiplierLabel(Object? v) {
  final n = (v is num) ? v.toInt() : 0;
  if (n <= 0) return '-';
  return 'x$n';
}

String _customizationLabel(BuildContext context, Object? v) {
  final list = (v is List) ? v.map((e) => e.toString()).toSet() : <String>{};
  if (list.isEmpty) return '✕';
  const order = ['name', 'avatar', 'role', 'prompt', 'tools'];
  final labels = {
    'name': context.l10n.billingCustomName,
    'avatar': context.l10n.billingCustomAvatar,
    'role': context.l10n.billingCustomRole,
    'prompt': context.l10n.billingCustomPrompt,
    'tools': context.l10n.billingCustomTools,
  };
  final parts = [for (final k in order) if (list.contains(k)) labels[k]!];
  return parts.join('·');
}

class _CurrentCard extends StatelessWidget {
  const _CurrentCard({required this.sub});
  final Map<String, dynamic> sub;

  @override
  Widget build(BuildContext context) {
    final usage = (sub['usage'] as Map?)?.cast<String, dynamic>();
    final used = (usage?['tokens_used'] as num?)?.toInt() ?? 0;
    final limit = (usage?['token_limit'] as num?)?.toInt() ?? 0;
    final ratio = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
    final pct = limit > 0 ? ((used / limit) * 100).round().clamp(0, 100) : 0;
    final maxAssistants = sub['max_assistants'];
    final activeAssistants = (sub['active_assistants'] as num?)?.toInt();
    final nearLimit = ratio >= 0.9;
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.billingCurrentPlan,
                style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 4),
            Text(
              '${sub['plan'] ?? 'free'} · ${_gradeLabel(context, sub['grade'] as String?)}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (sub['status'] != null && sub['status'] != 'active')
              Text(context.l10n.billingStatus('${sub['status']}'),
                  style: Theme.of(context).textTheme.bodySmall),
            // BL-37: 무료 체험(Single) 진행 중이면 잔여일 배너를 강조 노출.
            if (sub['trialing'] == true) _TrialBanner(sub: sub),
            if (activeAssistants != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.l10n.billingActiveAssistants(
                      activeAssistants, _assistantsLabel(context, maxAssistants)),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 12),
            if (limit > 0) ...[
              LinearProgressIndicator(value: ratio),
              const SizedBox(height: 4),
              Text(context.l10n.billingMonthlyUsagePercent(pct),
                  style: Theme.of(context).textTheme.bodySmall),
              if (nearLimit)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    context.l10n.billingNearLimit,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// BL-37: 무료 체험 잔여일 배너. trialing 상태일 때만 렌더된다(호출부에서 가드).
/// 서버 `trial_days_remaining`(int, 올림)을 KRDS 톤의 강조 컨테이너로 보여준다.
class _TrialBanner extends StatelessWidget {
  const _TrialBanner({required this.sub});
  final Map<String, dynamic> sub;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = (sub['trial_days_remaining'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.card_giftcard, size: 18, color: scheme.onTertiaryContainer),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                context.l10n.billingTrialRemaining(days),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onTertiaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 요금제 비교표 — 행: 기능, 열: 플랜(서버 제공 전체). 현재 플랜 열을 강조.
class _ComparisonTable extends StatelessWidget {
  const _ComparisonTable({required this.tiers, required this.currentKey});
  final List<Map<String, dynamic>> tiers;
  final String currentKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(context).textTheme.bodySmall;
    final headStyle = Theme.of(context).textTheme.labelMedium;

    TableRow row(String label, String Function(Map<String, dynamic>) cell) {
      return TableRow(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(label, style: labelStyle),
        ),
        for (final t in tiers)
          Container(
            color: t['key'] == currentKey
                ? scheme.primaryContainer.withValues(alpha: 0.4)
                : null,
            padding: const EdgeInsets.all(8),
            alignment: Alignment.center,
            child: Text(cell(t),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall),
          ),
      ]);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Table(
          border: TableBorder(
            horizontalInside: BorderSide(color: scheme.outlineVariant, width: 0.5),
          ),
          columnWidths: const {0: FlexColumnWidth(1.3)},
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(children: [
              const SizedBox(),
              for (final t in tiers)
                Container(
                  color: t['key'] == currentKey
                      ? scheme.primaryContainer.withValues(alpha: 0.4)
                      : null,
                  padding: const EdgeInsets.all(8),
                  alignment: Alignment.center,
                  child: Column(children: [
                    Text(t['label'] as String? ?? t['key'] as String? ?? '',
                        style: headStyle, textAlign: TextAlign.center),
                    if (t['key'] == currentKey)
                      Text(context.l10n.billingInUse,
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: scheme.primary)),
                  ]),
                ),
            ]),
            row(context.l10n.billingRowAssistants,
                (t) => _assistantsLabel(context, t['max_assistants'])),
            row(context.l10n.billingRowTokens,
                (t) => _multiplierLabel(t['token_multiplier'])),
            row(
                context.l10n.billingRowGrade,
                (t) => (t['grade'] == 'senior')
                    ? context.l10n.billingGradeSeniorShort
                    : context.l10n.billingGradeJuniorShort),
            row(context.l10n.billingRowCustomization,
                (t) => _customizationLabel(context, t['customization'])),
            row(context.l10n.billingRowMcp, (t) {
              final n = t['mcp_limit'];
              return (n is num && n > 0)
                  ? context.l10n.billingCountUnit('$n')
                  : '✕';
            }),
            row(context.l10n.billingRowPrice, (t) {
              final key = t['key'];
              if (key == 'enterprise') return context.l10n.billingNegotiable;
              return _won(context, t['price_krw']);
            }),
          ],
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.current, required this.onSelect});
  final Map<String, dynamic> plan;
  final bool current;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final key = plan['key'] as String?;
    final isEnterprise = key == 'enterprise';
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: current ? scheme.primary : scheme.outlineVariant,
          width: current ? 2 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Text(
                        plan['label'] as String? ??
                            plan['key'] as String? ??
                            context.l10n.billingPlanFallback,
                        style: Theme.of(context).textTheme.titleMedium),
                    if (current)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(context.l10n.billingInUse,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: scheme.primary)),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                      context.l10n.billingPlanSubtitle(
                          _gradeLabel(context, plan['grade'] as String?),
                          _assistantsLabel(context, plan['max_assistants']),
                          _multiplierLabel(plan['token_multiplier'])),
                      style: Theme.of(context).textTheme.bodySmall),
                  Text(
                      isEnterprise
                          ? context.l10n.billingNegotiable
                          : _won(context, plan['price_krw']),
                      style: Theme.of(context).textTheme.titleSmall),
                ],
              ),
            ),
            current
                ? const Icon(Icons.check_circle)
                : OutlinedButton(
                    onPressed: onSelect,
                    child: Text(isEnterprise
                        ? context.l10n.billingInquire
                        : context.l10n.billingSelect)),
          ],
        ),
      ),
    );
  }
}
