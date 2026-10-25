import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../chat/chat_providers.dart';
import 'profile_card_view.dart';
import 'qr/qr_scan_view.dart';
import 'qr_providers.dart';

/// QR 명함 화면 — "내 QR"(표시·명함 편집)과 "스캔"(카메라+직접 입력) 두 탭.
class QrCardScreen extends ConsumerWidget {
  const QrCardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.profileQrTitle),
          bottom: TabBar(tabs: [
            Tab(text: context.l10n.qrTabMine, icon: const Icon(Icons.qr_code_2)),
            Tab(text: context.l10n.qrTabScan, icon: const Icon(Icons.qr_code_scanner)),
          ]),
        ),
        body: const TabBarView(children: [
          _MyQrTab(),
          _ScanTab(),
        ]),
      ),
    );
  }
}

class _MyQrTab extends ConsumerWidget {
  const _MyQrTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final qr = ref.watch(myQrProvider);
    return qr.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(context.l10n.qrLoadFailed('$e'))),
      data: (data) {
        final link = data['link'] as String? ?? '';
        final token = data['token'] as String? ?? '';
        final card = (data['card'] as Map?)?.cast<String, dynamic>() ?? const {};
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: QrImageView(
                  data: link.isNotEmpty ? link : token,
                  version: QrVersions.auto,
                  size: 220,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(context.l10n.qrScanHint,
                  style: Theme.of(context).textTheme.bodySmall),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(token,
                      style: Theme.of(context).textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  tooltip: context.l10n.qrCopyCode,
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: token));
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(context.l10n.qrCodeCopied)));
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (card.isNotEmpty) ProfileCardView(card: card),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              icon: const Icon(Icons.edit),
              label: Text(context.l10n.cardEditTitle),
              onPressed: () => context.push('/qr/edit'),
            ),
          ],
        );
      },
    );
  }
}

class _ScanTab extends ConsumerStatefulWidget {
  const _ScanTab();

  @override
  ConsumerState<_ScanTab> createState() => _ScanTabState();
}

class _ScanTabState extends ConsumerState<_ScanTab> {
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  /// 토큰으로 상대 명함 미리보기 → 시트에서 "대화 시작".
  Future<void> _resolve(String raw) async {
    if (_busy) return;
    final l10n = context.l10n;
    final token = extractQrToken(raw);
    if (token == null) {
      _snack(l10n.qrInvalidCode);
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await ref
          .read(apiClientProvider)
          .get('/users/by-token/$token');
      final card = (res['card'] as Map).cast<String, dynamic>();
      final isSelf = res['is_self'] == true;
      if (!mounted) return;
      await _showCardSheet(token, card, isSelf);
    } catch (e) {
      _snack(l10n.qrUserNotFound('$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showCardSheet(
      String token, Map<String, dynamic> card, bool isSelf) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ProfileCardView(card: card),
              const SizedBox(height: 16),
              if (isSelf)
                Text(context.l10n.qrOwnCard)
              else
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(context.l10n.qrStartChat),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _connect(token, card['name'] as String? ?? context.l10n.chatListConversation);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// QR 연결 — 상호 동의 간주, 즉시 DM 개설 후 채팅방으로.
  Future<void> _connect(String token, String name) async {
    final l10n = context.l10n;
    try {
      final res = await ref
          .read(apiClientProvider)
          .post('/users/connect-by-token', {'token': token});
      final convId = res['conversation_id'] as String?;
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      if (convId != null) context.push('/chat/$convId', extra: name);
    } catch (e) {
      _snack(l10n.qrConnectFailed('$e'));
    }
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (QrScanView.cameraSupported)
          Expanded(child: QrScanView(onCode: _resolve))
        else
          const Expanded(child: QrScanView(onCode: _noop)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                QrScanView.cameraSupported
                    ? context.l10n.qrOrEnterManually
                    : context.l10n.qrManualHelper,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _code,
                decoration: InputDecoration(
                  hintText: context.l10n.qrManualHint,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: _resolve,
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed:
                    _busy ? null : () => _resolve(_code.text),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(context.l10n.commonConfirm),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

void _noop(String _) {}
