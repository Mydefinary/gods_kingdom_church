import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/locale_controller.dart';
import 'records_providers.dart';

/// 질환·복약 조회 (조회 전용 — 기록은 채팅으로).
class HealthScreen extends ConsumerWidget {
  const HealthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conditions = ref.watch(conditionsProvider);
    final medications = ref.watch(medicationsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.healthTitle)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text(context.l10n.healthMedications,
              style: Theme.of(context).textTheme.titleSmall),
          medications.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text(context.l10n.healthLoadFailed(e.toString())),
            data: (list) => list.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(context.l10n.healthMedicationsEmpty),
                  )
                : Column(
                    children: [
                      for (final m in list)
                        ListTile(
                          leading: CircleAvatar(
                            child: Icon(m['active'] == true
                                ? Icons.medication
                                : Icons.medication_outlined),
                          ),
                          title: Text(m['name'] as String? ?? ''),
                          subtitle: Text([
                            if (m['dosage'] != null) m['dosage'] as String,
                            if (m['schedule'] != null) m['schedule'] as String,
                          ].join(' · ')),
                          trailing: Text(
                            m['last_taken_at'] != null
                                ? context.l10n.healthLastTaken(
                                    _fmtDateTime(m['last_taken_at'] as String))
                                : context.l10n.healthNoIntake,
                            textAlign: TextAlign.right,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
          ),
          const Divider(height: 24),
          Text(context.l10n.healthConditions,
              style: Theme.of(context).textTheme.titleSmall),
          conditions.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text(context.l10n.healthLoadFailed(e.toString())),
            data: (list) => list.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(context.l10n.healthConditionsEmpty),
                  )
                : Column(
                    children: [
                      for (final c in list)
                        ListTile(
                          leading: Icon(
                            c['status'] == 'active'
                                ? Icons.monitor_heart
                                : Icons.check_circle_outline,
                            color: c['status'] == 'active'
                                ? Theme.of(context).colorScheme.error
                                : null,
                          ),
                          title: Text(c['name'] as String? ?? ''),
                          subtitle: Text([
                            if (c['onset_date'] != null)
                              context.l10n.healthOnset(c['onset_date'] as String),
                            if (c['note'] != null) c['note'] as String,
                          ].join(' · ')),
                          trailing: Text(c['status'] == 'active'
                              ? context.l10n.healthActive
                              : context.l10n.healthCured),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  static String _fmtDateTime(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }
}
