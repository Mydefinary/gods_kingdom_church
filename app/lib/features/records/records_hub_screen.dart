import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/i18n/locale_controller.dart';
import 'records_providers.dart';

/// 기록 허브 — 채팅으로 쌓인 생활 기록의 조회 전용 대시보드.
class RecordsHubScreen extends ConsumerWidget {
  const RecordsHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminders = ref.watch(remindersProvider);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.recordsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          reminders.when(
            loading: () => const SizedBox.shrink(),
            error: (e, st) => const SizedBox.shrink(),
            data: (list) => list.isEmpty
                ? const SizedBox.shrink()
                : Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(context.l10n.recordsHubMaintenanceDue(list.length),
                              style: Theme.of(context).textTheme.titleSmall),
                          const SizedBox(height: 6),
                          for (final r in list)
                            Text('• ${r['vehicle_name']} · ${r['item']}'
                                '${r['next_due_date'] != null ? ' (${r['next_due_date']} 예정)' : ''}'
                                '${r['next_due_km'] != null ? ' (${r['next_due_km']}km 예정)' : ''}'),
                        ],
                      ),
                    ),
                  ),
          ),
          _HubTile(
            icon: Icons.checklist,
            title: context.l10n.recordsHubScheduleTitle,
            subtitle: context.l10n.recordsHubScheduleSubtitle,
            onTap: () => context.push('/records/schedule'),
          ),
          _HubTile(
            icon: Icons.family_restroom,
            title: context.l10n.recordsHubFamilyTitle,
            subtitle: context.l10n.recordsHubFamilySubtitle,
            onTap: () => context.push('/records/family'),
          ),
          _HubTile(
            icon: Icons.directions_car,
            title: context.l10n.recordsHubVehiclesTitle,
            subtitle: context.l10n.recordsHubVehiclesSubtitle,
            onTap: () => context.push('/records/vehicles'),
          ),
          _HubTile(
            icon: Icons.medication,
            title: context.l10n.recordsHubHealthTitle,
            subtitle: context.l10n.recordsHubHealthSubtitle,
            onTap: () => context.push('/records/health'),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.recordsHubFooter,
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _HubTile extends StatelessWidget {
  const _HubTile(
      {required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: CircleAvatar(child: Icon(icon)),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
