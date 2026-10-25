import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import 'admin_providers.dart';

/// 운영자 어드민 — 비서 템플릿 목록/생성/편집/게시 토글 (BL-16).
///
/// 운영자(/me is_admin)만 진입한다(라우트 가드 + 화면 자체 가드). 일반 사용자가 직접
/// URL로 들어와도 비어 있는 안내를 보여주고 어떤 변경도 하지 못한다(서버가 403).
class AdminTemplatesScreen extends ConsumerWidget {
  const AdminTemplatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAdmin = ref.watch(isAdminProvider);
    if (!isAdmin) {
      return Scaffold(
        appBar: AppBar(title: Text(context.l10n.adminTemplatesTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(context.l10n.adminTemplatesForbidden,
                textAlign: TextAlign.center),
          ),
        ),
      );
    }

    final templates = ref.watch(adminTemplatesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.adminTemplatesTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(context, ref, null),
        icon: const Icon(Icons.add),
        label: Text(context.l10n.adminNewTemplate),
      ),
      body: templates.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(context.l10n.adminLoadFailed('$e'),
                textAlign: TextAlign.center)),
        data: (items) => RefreshIndicator(
          onRefresh: () async => ref.invalidate(adminTemplatesProvider),
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: items.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) => _TemplateTile(
              template: items[i],
              onEdit: () => _openEditor(context, ref, items[i]),
              onTogglePublish: () => _togglePublish(context, ref, items[i]),
              onDelete: () => _delete(context, ref, items[i]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic>? template,
  ) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TemplateEditor(template: template),
    );
    if (saved == true) ref.invalidate(adminTemplatesProvider);
  }

  Future<void> _togglePublish(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> t,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final key = t['key'] as String;
    final published = t['published'] == true;
    final action = published ? 'unpublish' : 'publish';
    try {
      await ref
          .read(apiClientProvider)
          .post('/admin/assistant-templates/$key/$action', {});
      ref.invalidate(adminTemplatesProvider);
      messenger.showSnackBar(SnackBar(
          content: Text(
              published ? l10n.adminUnpublished : l10n.adminPublished)));
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text(l10n.adminActionFailed('$e'))));
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> t,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final key = t['key'] as String;
    if (t['is_protected'] == true) {
      messenger.showSnackBar(
          SnackBar(content: Text(l10n.adminCannotDeleteProtected)));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.adminDeleteTitle),
        content: Text(context.l10n.adminDeleteConfirm('${t['name']}')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.l10n.commonCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.l10n.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).delete('/admin/assistant-templates/$key');
      ref.invalidate(adminTemplatesProvider);
      messenger.showSnackBar(SnackBar(content: Text(l10n.adminDeleted)));
    } catch (e) {
      // 409(사용 중) 등 서버 메시지를 그대로 노출.
      messenger.showSnackBar(
          SnackBar(content: Text(l10n.adminDeleteFailed('$e'))));
    }
  }
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.template,
    required this.onEdit,
    required this.onTogglePublish,
    required this.onDelete,
  });

  final Map<String, dynamic> template;
  final VoidCallback onEdit;
  final VoidCallback onTogglePublish;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final published = template['published'] == true;
    final isMain = template['is_main'] == true;
    final protected = template['is_protected'] == true;
    final emoji = (template['emoji'] as String?) ?? '🤖';
    final name = (template['name'] as String?) ?? '';
    final key = (template['key'] as String?) ?? '';
    final plan = (template['required_plan'] as String?) ?? 'free';
    final version = template['version'] ?? 1;
    return ListTile(
      leading: CircleAvatar(child: Text(emoji)),
      title: Row(
        children: [
          Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 6),
          if (isMain)
            _Chip(label: context.l10n.adminChipMain, color: Colors.indigo),
        ],
      ),
      subtitle: Text('$key · $plan · v$version'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Chip(
            label: published
                ? context.l10n.adminChipPublished
                : context.l10n.adminChipDraft,
            color: published ? Colors.green : Colors.grey,
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'edit':
                  onEdit();
                case 'publish':
                  onTogglePublish();
                case 'delete':
                  onDelete();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'edit', child: Text(context.l10n.adminMenuEdit)),
              PopupMenuItem(
                value: 'publish',
                // 메인은 비게시 불가(서버 가드) — 메뉴에서도 숨김.
                enabled: !(isMain && published),
                child: Text(published
                    ? context.l10n.adminMenuUnpublish
                    : context.l10n.adminMenuPublish),
              ),
              PopupMenuItem(
                value: 'delete',
                enabled: !protected,
                child: Text(context.l10n.commonDelete),
              ),
            ],
          ),
        ],
      ),
      onTap: onEdit,
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// 템플릿 생성/편집 폼. template==null이면 신규(POST), 있으면 편집(PUT).
class _TemplateEditor extends ConsumerStatefulWidget {
  const _TemplateEditor({this.template});
  final Map<String, dynamic>? template;

  @override
  ConsumerState<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends ConsumerState<_TemplateEditor> {
  late final TextEditingController _key;
  late final TextEditingController _name;
  late final TextEditingController _emoji;
  late final TextEditingController _description;
  late final TextEditingController _category;
  late final TextEditingController _persona;
  String _requiredPlan = 'free';
  final Set<String> _tools = {};
  bool _saving = false;

  static const _plans = ['free', 'basic', 'pro', 'enterprise'];

  bool get _isNew => widget.template == null;

  @override
  void initState() {
    super.initState();
    final t = widget.template;
    _key = TextEditingController(text: (t?['key'] as String?) ?? '');
    _name = TextEditingController(text: (t?['name'] as String?) ?? '');
    _emoji = TextEditingController(text: (t?['emoji'] as String?) ?? '');
    _description =
        TextEditingController(text: (t?['description'] as String?) ?? '');
    _category =
        TextEditingController(text: (t?['category'] as String?) ?? 'general');
    _persona = TextEditingController(text: (t?['persona'] as String?) ?? '');
    _requiredPlan = (t?['required_plan'] as String?) ?? 'free';
    final existingTools = (t?['allowed_tools'] as List?)?.cast<String>() ?? [];
    _tools.addAll(existingTools);
  }

  @override
  void dispose() {
    _key.dispose();
    _name.dispose();
    _emoji.dispose();
    _description.dispose();
    _category.dispose();
    _persona.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final persona = _persona.text.trim();
    if (name.isEmpty || persona.isEmpty) {
      _snack(context.l10n.adminNamePersonaRequired);
      return;
    }
    if (_isNew && _key.text.trim().isEmpty) {
      _snack(context.l10n.adminKeyRequired);
      return;
    }
    setState(() => _saving = true);
    final api = ref.read(apiClientProvider);
    final saveFailedMsg = context.l10n.commonSaveFailed;
    try {
      final body = <String, dynamic>{
        'name': name,
        'persona': persona,
        'emoji': _emoji.text.trim().isEmpty ? null : _emoji.text.trim(),
        'description':
            _description.text.trim().isEmpty ? null : _description.text.trim(),
        'category': _category.text.trim().isEmpty
            ? 'general'
            : _category.text.trim(),
        'required_plan': _requiredPlan,
        'allowed_tools': _tools.toList(),
      };
      if (_isNew) {
        body['key'] = _key.text.trim();
        await api.post('/admin/assistant-templates', body);
      } else {
        await api.put(
            '/admin/assistant-templates/${widget.template!['key']}', body);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _snack(saveFailedMsg('$e'));
    } finally {
      if (mounted) setState(() => _saving = false);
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
    final tools = ref.watch(adminToolsProvider);
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
                _isNew
                    ? context.l10n.adminEditorNewTitle
                    : context.l10n.adminEditorEditTitle,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: _key,
              enabled: _isNew, // key는 생성 시에만(불변).
              decoration: InputDecoration(
                labelText: context.l10n.adminFieldKey,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              SizedBox(
                width: 80,
                child: TextField(
                  controller: _emoji,
                  decoration: InputDecoration(
                      labelText: context.l10n.adminFieldEmoji,
                      border: const OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _name,
                  decoration: InputDecoration(
                      labelText: context.l10n.adminFieldName,
                      border: const OutlineInputBorder()),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              maxLength: 500,
              decoration: InputDecoration(
                  labelText: context.l10n.adminFieldDescription,
                  border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _category,
              decoration: InputDecoration(
                labelText: context.l10n.adminFieldCategory,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _requiredPlan,
              decoration: InputDecoration(
                  labelText: context.l10n.adminFieldRequiredPlan,
                  border: const OutlineInputBorder()),
              items: [
                for (final p in _plans)
                  DropdownMenuItem(value: p, child: Text(p)),
              ],
              onChanged: (v) => setState(() => _requiredPlan = v ?? 'free'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _persona,
              minLines: 4,
              maxLines: 12,
              decoration: InputDecoration(
                labelText: context.l10n.adminFieldPersona,
                alignLabelWithHint: true,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Text(context.l10n.adminFieldTools,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            tools.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Text(context.l10n.adminToolsLoadFailed('$e')),
              data: (names) => Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final n in names)
                    FilterChip(
                      label: Text(n, style: const TextStyle(fontSize: 12)),
                      selected: _tools.contains(n),
                      onSelected: (sel) => setState(() {
                        if (sel) {
                          _tools.add(n);
                        } else {
                          _tools.remove(n);
                        }
                      }),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_isNew
                      ? context.l10n.adminCreate
                      : context.l10n.commonSave),
            ),
            const SizedBox(height: 8),
            if (_isNew)
              Text(context.l10n.adminCreateHint,
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}
