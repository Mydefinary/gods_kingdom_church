import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import '../chat/chat_providers.dart';
import '../profile/image_crop_util.dart';
import '../profile/profile_photo_editor.dart';
import 'assistant_directory_screen.dart';

/// 비서 사진 업로드 제한(사용자 프로필 표시본과 동일 기준).
const _maxUploadBytes = 5 * 1024 * 1024; // 표시본 5MB
const _maxEdgePx = 1024; // 표시본 긴 변 다운스케일 기준

/// 비서별 설정 — 이름·푸시·메인 통지·fast-path 키워드·역할 커스터마이징(구독).
class AssistantSettingsScreen extends ConsumerStatefulWidget {
  const AssistantSettingsScreen({super.key, required this.assistant});
  final Map<String, dynamic> assistant;

  @override
  ConsumerState<AssistantSettingsScreen> createState() => _AssistantSettingsScreenState();
}

class _AssistantSettingsScreenState extends ConsumerState<AssistantSettingsScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.assistant['custom_name'] as String? ?? '');
  late final TextEditingController _keywords = TextEditingController(
      text: [for (final k in (widget.assistant['keywords'] as List? ?? const [])) k].join(', '));
  late final TextEditingController _role =
      TextEditingController(text: widget.assistant['custom_role'] as String? ?? '');
  late final TextEditingController _prompt =
      TextEditingController(text: widget.assistant['custom_prompt'] as String? ?? '');
  late bool _push = widget.assistant['push_enabled'] != false;
  late bool _notifyMain = widget.assistant['notify_main'] != false;
  // 선택된 도구(custom_tools). null=템플릿 전체 사용(미커스텀) → 전체 체크 상태로 표시.
  late Set<String>? _selectedTools = _initSelectedTools();
  bool _saving = false;
  bool _uploadingPhoto = false;
  // 업로드/삭제 직후 화면에 즉시 반영하기 위한 로컬 avatar_url 상태(목록값 초기화).
  late String? _avatarUrl = widget.assistant['avatar_url'] as String?;

  bool get _isMain => widget.assistant['is_main'] == true;
  // 요금제별 허용 커스터마이징 필드(name/avatar/role/prompt/tools) — 서버 단일 출처.
  Set<String> get _level => {
        for (final f in (widget.assistant['customization_level'] as List? ?? const []))
          f as String
      };
  bool get _customAllowed =>
      widget.assistant['customization_allowed'] == true || _level.contains('role');
  bool get _promptAllowed => _level.contains('prompt'); // Pro+
  bool get _toolsAllowed => _level.contains('tools'); // Pro+
  List<Map<String, dynamic>> get _availableTools => [
        for (final t in (widget.assistant['available_tools'] as List? ?? const []))
          (t as Map).cast<String, dynamic>()
      ];

  /// custom_tools 초기 선택값. null(미커스텀)이면 전체 도구를 선택 상태로 둔다.
  Set<String>? _initSelectedTools() {
    final raw = widget.assistant['custom_tools'] as List?;
    if (raw == null) return null; // 전체 사용
    return {for (final n in raw) n as String};
  }

  String get _key => widget.assistant['key'] as String;
  String get _displayName =>
      _name.text.trim().isNotEmpty
          ? _name.text.trim()
          : (widget.assistant['name'] as String? ??
              widget.assistant['default_name'] as String? ??
              context.l10n.assistantFallbackName);

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// 비서 사진 변경: 선택(image_picker) → 원형 크롭(ProfilePhotoEditor, 1024 표시본) → 업로드.
  Future<void> _changePhoto() async {
    if (_uploadingPhoto) return;
    final l10n = context.l10n;
    final picker = ImagePicker();
    final XFile? picked;
    try {
      picked = await picker.pickImage(source: ImageSource.gallery);
    } catch (e) {
      _snack(l10n.photoLoadFailed('$e'));
      return;
    }
    if (picked == null) return;

    final bytes = await picked.readAsBytes();
    if (!mounted) return;

    final Uint8List? cropped = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ProfilePhotoEditor(imageBytes: bytes),
      ),
    );
    if (cropped == null) return; // 편집 취소

    setState(() => _uploadingPhoto = true);
    try {
      final resized = await downscaleToMaxEdge(cropped, maxEdge: _maxEdgePx);
      if (resized.length > _maxUploadBytes) {
        _snack(l10n.photoTooLargePickAnother);
        return;
      }
      final res = await ref.read(apiClientProvider).postMultipart(
            '/assistants/$_key/photo',
            bytes: resized,
            filename: 'assistant_avatar.png',
          );
      final url = res['avatar_url'] as String? ?? '/assistants/$_key/photo';
      _refreshPhoto(url);
      if (mounted) setState(() => _avatarUrl = url);
      _snack(l10n.assistantPhotoChanged);
    } catch (e) {
      _snack(l10n.photoUploadFailed('$e'));
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _removePhoto() async {
    if (_uploadingPhoto) return;
    final l10n = context.l10n;
    setState(() => _uploadingPhoto = true);
    try {
      await ref.read(apiClientProvider).delete('/assistants/$_key/photo');
      if (_avatarUrl != null) _refreshPhoto(_avatarUrl!);
      if (mounted) setState(() => _avatarUrl = null);
      _snack(l10n.assistantPhotoDeleted);
    } catch (e) {
      _snack(l10n.photoDeleteFailed('$e'));
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  /// 사진 캐시 무효화 + 비서 목록(아바타 표시) 새로고침.
  void _refreshPhoto(String url) {
    ref.invalidate(userPhotoProvider(url));
    ref.invalidate(assistantsProvider);
  }

  Future<void> _onAvatarTap() async {
    final hasPhoto = _avatarUrl != null;
    await showModalBottomSheet<void>(
      context: context,
      // 셸(하단 NavigationBar) 위로 띄워 nav 바와 겹치지 않게 한다.
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.l10n.assistantChangePhoto),
              onTap: () {
                Navigator.pop(ctx);
                _changePhoto();
              },
            ),
            if (hasPhoto) ...[
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.delete_outline,
                    color: Theme.of(ctx).colorScheme.error),
                title: Text(context.l10n.photoDelete,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () {
                  Navigator.pop(ctx);
                  _removePhoto();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _keywords.dispose();
    _role.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final key = widget.assistant['key'];
    final body = <String, dynamic>{
      'custom_name': _name.text.trim().isEmpty ? null : _name.text.trim(),
      'push_enabled': _push,
      'notify_main': _notifyMain,
      'keywords': [
        for (final k in _keywords.text.split(',')) if (k.trim().isNotEmpty) k.trim()
      ],
    };
    if (_customAllowed) {
      body['custom_role'] = _role.text.trim().isEmpty ? null : _role.text.trim();
    }
    // 프롬프트 전체 대체(Pro+) — 권한 있을 때만 전송(게이팅).
    if (_promptAllowed) {
      body['custom_prompt'] = _prompt.text.trim().isEmpty ? null : _prompt.text.trim();
    }
    // 도구 화이트리스트(Pro+) — 전체 선택이면 null(미커스텀), 일부면 부분집합 전송.
    if (_toolsAllowed) {
      final all = _availableTools.map((t) => t['name'] as String).toSet();
      final sel = _selectedTools;
      body['custom_tools'] =
          (sel == null || sel.containsAll(all)) ? null : sel.toList();
    }
    try {
      await ref.read(apiClientProvider).put('/assistants/$key/settings', body);
      ref.invalidate(assistantsProvider);
      ref.read(conversationsProvider.notifier).refresh(); // 이름 변경 → 목록 제목 갱신
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.commonSaveFailed('$e'))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.assistant;
    return Scaffold(
      appBar: AppBar(
          title: Text(
              '${a['emoji'] != null ? '${a['emoji']} ' : ''}'
              '${context.l10n.assistantSettingsTitle((a['default_name'] ?? a['name'] ?? context.l10n.assistantFallbackName) as String)}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: _EditableAssistantAvatar(
              name: _displayName,
              emoji: a['emoji'] as String?,
              avatarUrl: _avatarUrl,
              uploading: _uploadingPhoto,
              onTap: _onAvatarTap,
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(context.l10n.assistantTapToChangePhoto,
                style: Theme.of(context).textTheme.bodySmall),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            maxLength: 50,
            decoration: InputDecoration(
              labelText: context.l10n.assistantNameLabel,
              hintText: a['default_name'] as String? ?? context.l10n.assistantFallbackName,
              border: const OutlineInputBorder(),
              helperText: context.l10n.assistantNameHelper,
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.assistantPushTitle),
            subtitle: Text(context.l10n.assistantPushSubtitle),
            value: _push,
            onChanged: (v) => setState(() => _push = v),
          ),
          if (!_isMain)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.assistantSummaryTitle),
              subtitle: Text(context.l10n.assistantSummarySubtitle),
              value: _notifyMain,
              onChanged: (v) => setState(() => _notifyMain = v),
            ),
          if (!_isMain) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _keywords,
              decoration: InputDecoration(
                labelText: context.l10n.assistantKeywordsLabel,
                hintText: context.l10n.assistantKeywordsHint,
                border: const OutlineInputBorder(),
                helperText: context.l10n.assistantKeywordsHelper,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _role,
              enabled: _customAllowed,
              minLines: 3,
              maxLines: 6,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: context.l10n.assistantRoleCustomTitle,
                hintText: context.l10n.assistantRoleCustomHint,
                border: const OutlineInputBorder(),
                helperText: _customAllowed
                    ? context.l10n.assistantRoleCustomHelper
                    : context.l10n.assistantRoleCustomLocked,
              ),
            ),
            const SizedBox(height: 20),
            _buildPromptSection(context),
            const SizedBox(height: 20),
            _buildToolsSection(context),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.l10n.commonSave),
            ),
          ),
        ],
      ),
    );
  }

  /// 시스템 프롬프트 전체 대체(Pro+). 권한 없으면 잠금 + 업그레이드 안내.
  Widget _buildPromptSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(context.l10n.assistantSystemPromptTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (!_promptAllowed) ...[
              const SizedBox(width: 6),
              const Icon(Icons.lock_outline, size: 16),
            ],
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _prompt,
          enabled: _promptAllowed,
          minLines: 4,
          maxLines: 10,
          maxLength: 4000,
          decoration: InputDecoration(
            labelText: context.l10n.assistantSystemPromptSubtitle,
            hintText: context.l10n.assistantSystemPromptHint,
            border: const OutlineInputBorder(),
            helperText: _promptAllowed
                ? context.l10n.assistantSystemPromptHelper
                : context.l10n.assistantSystemPromptLocked,
          ),
        ),
      ],
    );
  }

  /// 도구 화이트리스트(Pro+) — 비서가 쓸 도구를 선택(축소만 가능). 권한 없으면 잠금 안내.
  Widget _buildToolsSection(BuildContext context) {
    final tools = _availableTools;
    if (tools.isEmpty) return const SizedBox.shrink();
    final all = tools.map((t) => t['name'] as String).toSet();
    final selected = _selectedTools ?? all; // null=전체 사용

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(context.l10n.assistantToolsTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (!_toolsAllowed) ...[
              const SizedBox(width: 6),
              const Icon(Icons.lock_outline, size: 16),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          _toolsAllowed
              ? context.l10n.assistantToolsSubtitle
              : context.l10n.assistantToolsLocked,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        for (final t in tools)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(t['name'] as String),
            subtitle: (t['label'] as String?)?.isNotEmpty == true
                ? Text(t['label'] as String,
                    maxLines: 1, overflow: TextOverflow.ellipsis)
                : null,
            value: selected.contains(t['name']),
            onChanged: _toolsAllowed
                ? (v) {
                    setState(() {
                      final next = {...(_selectedTools ?? all)};
                      if (v == true) {
                        next.add(t['name'] as String);
                      } else {
                        next.remove(t['name'] as String);
                      }
                      _selectedTools = next;
                    });
                  }
                : null,
          ),
      ],
    );
  }
}

/// 탭하면 사진을 바꿀 수 있는 원형 비서 아바타.
/// avatar_url이 있으면 헤더 인증 바이트(userPhotoProvider)로 원형 썸네일,
/// 없으면 이모지(있으면) 또는 이니셜 아바타. 우하단 카메라 배지, 업로드 중 스피너.
class _EditableAssistantAvatar extends ConsumerWidget {
  const _EditableAssistantAvatar({
    required this.name,
    required this.emoji,
    required this.avatarUrl,
    required this.uploading,
    required this.onTap,
  });

  final String name;
  final String? emoji;
  final String? avatarUrl;
  final bool uploading;
  final VoidCallback onTap;

  static const double _radius = 44;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    Widget fallback() {
      if (emoji != null && emoji!.isNotEmpty) {
        return CircleAvatar(
          radius: _radius,
          backgroundColor: scheme.surfaceContainerHighest,
          child: Text(emoji!, style: const TextStyle(fontSize: 34)),
        );
      }
      return Avatar(name: name, radius: _radius);
    }

    Widget avatar;
    if (avatarUrl != null) {
      final photo = ref.watch(userPhotoProvider(avatarUrl!));
      final Uint8List? bytes = photo.maybeWhen(
        data: (b) => (b != null && b.isNotEmpty) ? b : null,
        orElse: () => null,
      );
      if (bytes != null) {
        avatar = ClipOval(
          child: Image.memory(
            bytes,
            width: _radius * 2,
            height: _radius * 2,
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
        );
      } else if (photo.isLoading) {
        avatar = const SizedBox(
          width: _radius * 2,
          height: _radius * 2,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        );
      } else {
        avatar = fallback();
      }
    } else {
      avatar = fallback();
    }

    return Semantics(
      button: true,
      label: context.l10n.assistantChangePhoto,
      child: GestureDetector(
        onTap: uploading ? null : onTap,
        child: Stack(
          alignment: Alignment.center,
          children: [
            avatar,
            if (uploading)
              Container(
                width: _radius * 2,
                height: _radius * 2,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black38,
                ),
                child: const Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 2),
                ),
                child: Icon(Icons.photo_camera, size: 16, color: scheme.onPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
