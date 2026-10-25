import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import 'qr_providers.dart';

/// 내 명함(ProfileCard) 편집 화면 — 자유 필드 입력 후 서버에 저장.
class CardEditScreen extends ConsumerStatefulWidget {
  const CardEditScreen({super.key});

  @override
  ConsumerState<CardEditScreen> createState() => _CardEditScreenState();
}

class _CardEditScreenState extends ConsumerState<CardEditScreen> {
  final _name = TextEditingController();
  final _title = TextEditingController();
  final _org = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _intro = TextEditingController();

  bool _loaded = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _org.dispose();
    _phone.dispose();
    _email.dispose();
    _intro.dispose();
    super.dispose();
  }

  void _fill(Map<String, dynamic> card) {
    if (_loaded) return;
    _loaded = true;
    _name.text = card['name'] as String? ?? '';
    _title.text = card['title'] as String? ?? '';
    _org.text = card['org'] as String? ?? '';
    _phone.text = card['phone'] as String? ?? '';
    _email.text = card['email'] as String? ?? '';
    _intro.text = card['intro'] as String? ?? '';
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(apiClientProvider).patch('/users/me/card', {
        'card_name': _name.text.trim(),
        'card_title': _title.text.trim(),
        'card_org': _org.text.trim(),
        'card_phone': _phone.text.trim(),
        'card_email': _email.text.trim(),
        'card_intro': _intro.text.trim(),
      });
      ref.invalidate(myCardProvider);
      ref.invalidate(myQrProvider);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.cardSaved)));
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.commonSaveFailed('$e'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = ref.watch(myCardProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.cardEditTitle)),
      body: card.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(context.l10n.cardLoadFailed('$e'))),
        data: (data) {
          _fill(data);
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              _field(_name, context.l10n.cardFieldName, Icons.person_outline),
              _field(_title, context.l10n.cardFieldRole, Icons.badge_outlined),
              _field(_org, context.l10n.cardFieldOrg, Icons.business_outlined),
              _field(_phone, context.l10n.cardFieldPhone, Icons.phone_outlined,
                  keyboard: TextInputType.phone),
              _field(_email, context.l10n.cardFieldEmail, Icons.email_outlined,
                  keyboard: TextInputType.emailAddress),
              _field(_intro, context.l10n.cardFieldBio, Icons.info_outline, maxLines: 4),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(context.l10n.commonSave),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _field(TextEditingController c, String label, IconData icon,
      {TextInputType? keyboard, int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        keyboardType: keyboard,
        minLines: 1,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
