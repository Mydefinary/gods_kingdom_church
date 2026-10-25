import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/i18n/locale_controller.dart';
import 'records_providers.dart';

class VehiclesScreen extends ConsumerWidget {
  const VehiclesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicles = ref.watch(vehiclesProvider);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.vehiclesTitle)),
      body: vehicles.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(context.l10n.vehiclesLoadFailed(e.toString()),
                textAlign: TextAlign.center)),
        data: (list) => list.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(context.l10n.vehiclesEmpty,
                      textAlign: TextAlign.center),
                ),
              )
            : ListView(
                children: [
                  for (final v in list)
                    ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.directions_car)),
                      title: Text(v['name'] as String? ?? ''),
                      subtitle: Text([
                        if (v['model'] != null) v['model'] as String,
                        if (v['plate_no'] != null) v['plate_no'] as String,
                        if (v['odometer_km'] != null) '${v['odometer_km']}km',
                      ].join(' · ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push(
                        '/records/vehicles/${v['id']}',
                        extra: v['name'] as String? ?? context.l10n.vehicleFallbackName,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// 차량 정비 이력 테이블 (조회 전용).
class VehicleDetailScreen extends ConsumerWidget {
  const VehicleDetailScreen({super.key, required this.vehicleId, required this.name});

  final String vehicleId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(vehicleRecordsProvider(vehicleId));

    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: records.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(context.l10n.vehiclesLoadFailed(e.toString()),
                textAlign: TextAlign.center)),
        data: (list) => list.isEmpty
            ? Center(child: Text(context.l10n.vehicleRecordsEmpty))
            : SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.all(12),
                  child: DataTable(
                    columns: [
                      DataColumn(label: Text(context.l10n.vehicleColItem)),
                      DataColumn(label: Text(context.l10n.vehicleColDate)),
                      DataColumn(label: Text(context.l10n.vehicleColOdometer)),
                      DataColumn(label: Text(context.l10n.vehicleColCost)),
                      DataColumn(label: Text(context.l10n.vehicleColNextDue)),
                      DataColumn(label: Text(context.l10n.vehicleColMemo)),
                    ],
                    rows: [
                      for (final r in list)
                        DataRow(
                          color: r['due'] == true
                              ? WidgetStatePropertyAll(
                                  Theme.of(context).colorScheme.errorContainer)
                              : null,
                          cells: [
                            DataCell(Text(r['item'] as String? ?? '')),
                            DataCell(Text(r['performed_at'] as String? ?? '')),
                            DataCell(Text(
                                r['odometer_km'] != null ? '${r['odometer_km']}km' : '-')),
                            DataCell(Text(r['cost_won'] != null
                                ? NumberFormat.currency(
                                        locale:
                                            Localizations.localeOf(context).toString(),
                                        symbol: '₩',
                                        decimalDigits: 0)
                                    .format(r['cost_won'] as num)
                                : '-')),
                            DataCell(Text([
                              if (r['next_due_date'] != null) r['next_due_date'] as String,
                              if (r['next_due_km'] != null) '${r['next_due_km']}km',
                            ].join(' / ').ifEmpty('-'))),
                            DataCell(Text(r['memo'] as String? ?? '-')),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
