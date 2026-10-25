import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 외부 서비스 연결(MCP/REST) — 사용자가 원하는 서비스를 비서에 붙인다.
/// 구독 게이트: 무료는 연결 0개. 백엔드 계약: /connections (BL-05).
final connectionsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/connections');
  return [for (final c in res['connections'] as List) (c as Map).cast<String, dynamic>()];
});

class ConnectionsScreen extends ConsumerWidget {
  const ConnectionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conns = ref.watch(connectionsProvider);
    final me = ref.watch(meProvider);
    final allowed = (me.asData?.value['plan'] as String? ?? 'free') != 'free';

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.connectionsTitle)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_link),
        label: Text(context.l10n.connectionsAdd),
        onPressed: () => allowed
            ? _addDialog(context, ref)
            : _needSubscription(context),
      ),
      body: conns.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(context.l10n.connectionsLoadFailed('$e'), textAlign: TextAlign.center)),
        data: (list) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (!allowed)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(context.l10n.connectionsLockedTitle),
                  subtitle: Text(context.l10n.connectionsLockedSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/billing'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text(
                context.l10n.connectionsInfo,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.l10n.connectionsEmpty, textAlign: TextAlign.center),
              )
            else
              for (final c in list)
                Card(
                  child: ListTile(
                    leading: Icon(c['active'] == true ? Icons.cloud_done : Icons.cloud_off),
                    title: Text(c['name'] as String? ?? context.l10n.connectionsFallbackName),
                    subtitle: Text(c['kind'] == 'url'
                        ? (c['url'] as String? ?? 'HTTP MCP')
                        : (c['command'] as String? ?? 'stdio MCP')),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await ref.read(apiClientProvider).delete('/connections/${c['id']}');
                        ref.invalidate(connectionsProvider);
                      },
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  void _needSubscription(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.connectionsSubRequiredTitle),
        content: Text(context.l10n.connectionsSubRequiredBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.l10n.commonClose)),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.push('/billing');
            },
            child: Text(context.l10n.chatAttachViewPlan),
          ),
        ],
      ),
    );
  }

  Future<void> _addDialog(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController();
    final url = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.connectionsHttpDialogTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: InputDecoration(
                  labelText: context.l10n.connectionsNameLabel,
                  hintText: context.l10n.connectionsNameHint,
                  border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: url,
              decoration: InputDecoration(
                  labelText: context.l10n.connectionsUrlLabel,
                  hintText: 'https://...', border: const OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(context.l10n.connectionsConnect)),
        ],
      ),
    );
    if (saved != true) return;
    try {
      await ref.read(apiClientProvider).post('/connections', {
        'name': name.text.trim(),
        'kind': 'url',
        'url': url.text.trim(),
      });
      ref.invalidate(connectionsProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.connectionsConnectFailed('$e'))));
      }
    }
  }
}
