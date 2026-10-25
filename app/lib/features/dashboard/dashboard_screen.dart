import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/error_retry.dart';

/// 모니터링 대시보드 데이터 — GET /me/dashboard (본인 기준 집계).
/// 토큰 비용·메모리·작업 큐 헬스·쿼터를 한 화면에 요약한다.
final dashboardProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/me/dashboard');
});

/// 비서별 토큰 사용 비율(%) — GET /me/usage/by-assistant (BL-34).
/// 절대 토큰 수·비용은 받지 않고 비율(%)만 표시한다.
final byAssistantUsageProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/me/usage/by-assistant');
});

/// 운영 모니터링 대시보드 — 토큰 사용량/비용, 메모리, 비서 상태, 작업 큐/헬스.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(dashboardProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.dashboardTitle)),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(dashboardProvider),
        child: data.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          // ListView로 감싸 pull-to-refresh(RefreshIndicator) 제스처를 유지.
          error: (e, _) => ListView(
            children: [
              const SizedBox(height: 100),
              ErrorRetry(
                message: context.l10n.dashboardLoadFailed('$e'),
                onRetry: () => ref.invalidate(dashboardProvider),
              ),
            ],
          ),
          data: (d) => _DashboardBody(data: d),
        ),
      ),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.data});

  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final memory = (data['memory'] as Map?)?.cast<String, dynamic>() ?? {};
    final jobs = (data['jobs'] as Map?)?.cast<String, dynamic>() ?? {};
    final quota = (data['quota'] as Map?)?.cast<String, dynamic>();
    final assistantsToday =
        (data['assistants_today'] as Map?)?.cast<String, dynamic>() ?? {};
    final standingActive = (data['standing_active'] as num?)?.toInt() ?? 0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // ── 요약 카드: 메모리 수 · 헬스(실패) · 대기/처리중 ──
        Row(children: [
          Expanded(
            child: _SummaryCard(
              icon: Icons.psychology_outlined,
              label: context.l10n.dashboardMemory,
              value: '${(memory['total'] as num?)?.toInt() ?? 0}',
              sub: context.l10n.dashboardMemorySub,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _SummaryCard(
              icon: Icons.favorite_border,
              label: context.l10n.dashboardHealth,
              value: ((jobs['error'] as num?)?.toInt() ?? 0) == 0
                  ? context.l10n.dashboardHealthOk
                  : context.l10n.dashboardHealthWarn,
              sub: context.l10n.dashboardStandingCount(standingActive),
              danger: ((jobs['error'] as num?)?.toInt() ?? 0) > 0,
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: _SummaryCard(
              icon: Icons.bolt_outlined,
              label: context.l10n.dashboardPending,
              value:
                  '${(jobs['pending'] as num?)?.toInt() ?? 0 + ((jobs['running'] as num?)?.toInt() ?? 0)}',
              sub: context.l10n.dashboardJobsSub(
                  _fmt(jobs['done']), _fmt(jobs['error'])),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(child: SizedBox.shrink()),
        ]),

        const SizedBox(height: 20),

        // ── 쿼터 ──
        if (quota != null) ...[
          _SectionTitle(context.l10n.dashboardMonthQuota),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _QuotaBar(quota: quota),
            ),
          ),
          const SizedBox(height: 16),
        ],

        // ── 비서별 사용 비율(%) — BL-34. 절대 토큰·비용은 표시하지 않음 ──
        _SectionTitle(context.l10n.dashboardByAssistantTitle),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: _ByAssistantSection(),
          ),
        ),
        const SizedBox(height: 16),

        // ── 비서 오늘 활동 ──
        _SectionTitle(context.l10n.dashboardTodayActivity),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: assistantsToday.isEmpty
                ? Text(context.l10n.dashboardNoActivity)
                : Column(
                    children: [
                      for (final e in assistantsToday.entries)
                        _kv(e.key, _fmt(e.value)),
                    ],
                  ),
          ),
        ),

        const SizedBox(height: 16),

        // ── 최근 실패 ──
        _SectionTitle(context.l10n.dashboardRecentFailures),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _RecentFailures(
              failures: ((jobs['recent_failures'] as List?) ?? const [])
                  .cast<Map<String, dynamic>>(),
            ),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.sub,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String sub;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = danger ? scheme.error : scheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 18, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    style: Theme.of(context).textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis),
              ),
            ]),
            const SizedBox(height: 8),
            Text(value,
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(color: accent, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(sub,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant),
                overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }
}

class _QuotaBar extends StatelessWidget {
  const _QuotaBar({required this.quota});
  final Map<String, dynamic> quota;

  @override
  Widget build(BuildContext context) {
    final used = (quota['tokens_used'] as num?)?.toInt() ?? 0;
    final limit = (quota['token_limit'] as num?)?.toInt() ?? 0;
    // limit<=0(무료/미사용)은 0 나눗셈을 피하고 안내 문구만 표시한다.
    if (limit <= 0) {
      return Text(context.l10n.dashboardQuotaNoPlan,
          style: Theme.of(context).textTheme.bodyMedium);
    }
    final pct = ((used / limit) * 100).round().clamp(0, 100);
    final ratio = (used / limit).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: ratio, minHeight: 10),
        ),
        const SizedBox(height: 8),
        Text(context.l10n.dashboardQuotaPercentUsed(pct),
            style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}

/// 비서별 토큰 사용 비율(%) 섹션. 별도 AsyncValue.when으로 이 카드만
/// 로딩/에러를 흡수해 전체 화면이 깨지지 않게 한다. 절대 토큰·비용 미표시.
class _ByAssistantSection extends ConsumerWidget {
  const _ByAssistantSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(byAssistantUsageProvider);
    return usage.when(
      loading: () => const SizedBox(
        height: 36,
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
      error: (e, st) => Text(context.l10n.dashboardByAssistantEmpty),
      data: (d) {
        final items = ((d['items'] as List?) ?? const [])
            .cast<Map<String, dynamic>>();
        if (items.isEmpty) {
          return Text(context.l10n.dashboardByAssistantEmpty);
        }
        return Column(
          children: [
            for (final it in items) _ByAssistantRow(item: it),
          ],
        );
      },
    );
  }
}

class _ByAssistantRow extends StatelessWidget {
  const _ByAssistantRow({required this.item});
  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final rawName = item['name'] as String?;
    final name = (rawName == null || rawName.isEmpty)
        ? context.l10n.dashboardAssistantUnknown
        : rawName;
    final pct = (item['percent'] as num?)?.toDouble() ?? 0.0;
    final pctInt = pct.round().clamp(0, 100);
    final ratio = (pct / 100).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(name, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 8),
              Text(
                context.l10n.dashboardAssistantPercent(pctInt),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(value: ratio, minHeight: 8),
          ),
        ],
      ),
    );
  }
}

class _RecentFailures extends StatelessWidget {
  const _RecentFailures({required this.failures});
  final List<Map<String, dynamic>> failures;

  @override
  Widget build(BuildContext context) {
    if (failures.isEmpty) {
      return Text(context.l10n.dashboardNoFailures);
    }
    return Column(
      children: [
        for (final f in failures)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(Icons.error_outline,
                color: Theme.of(context).colorScheme.error),
            title: Text((f['kind'] as String?) ?? 'job'),
            subtitle: Text((f['error'] as String?) ?? '',
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
      ],
    );
  }
}

// ── 표시 헬퍼 ──

Widget _kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );

String _fmt(Object? n) {
  final v = (n as num?)?.toInt() ?? 0;
  final s = v.toString();
  final buf = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
