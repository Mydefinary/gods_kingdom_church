import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/error_retry.dart';
import '../../core/widgets/timezones.dart';
import 'image_crop_util.dart';
import '../records/records_providers.dart';
import 'profile_photo_editor.dart';
import 'profile_photo_viewer.dart';

/// 프로필 사진 업로드 제한.
const _maxUploadBytes = 5 * 1024 * 1024; // 표시본(크롭) 5MB
const _maxOriginalBytes = 12 * 1024 * 1024; // 원본 12MB (서버 한도와 일치)
const _maxEdgePx = 1024; // 표시본 업로드 전 긴 변 다운스케일 기준
const _maxOriginalEdgePx = 2048; // 원본 업로드 전 긴 변 다운스케일 기준

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _nickname = TextEditingController();
  final _bio = TextEditingController();
  final _legalName = TextEditingController();
  String _timezone = kDefaultTimezone;
  bool _editing = false;
  bool _saving = false;
  bool _uploadingPhoto = false;

  @override
  void dispose() {
    _nickname.dispose();
    _bio.dispose();
    _legalName.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(apiClientProvider).patch('/me', {
        'nickname': _nickname.text.trim(),
        'legal_name': _legalName.text.trim(),
        'bio': _bio.text.trim(),
        'timezone': _timezone,
      });
      ref.invalidate(meProvider);
      // 본명 저장 시 서버가 가계도 본인노드 표시명을 동기화하므로 즉시 반영.
      ref.invalidate(familyTreeProvider);
      ref.invalidate(upcomingBirthdaysProvider);
      if (mounted) setState(() => _editing = false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.profileSaveFailed('$e'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// 타임존 항목 탭 → 선택 다이얼로그 → PATCH /me 로 즉시 저장 후 화면 갱신.
  Future<void> _changeTimezone(String current) async {
    final picked = await showTimezonePicker(context, selected: current);
    if (picked == null || picked == current) return;
    try {
      await ref.read(apiClientProvider).patch('/me', {'timezone': picked});
      ref.invalidate(meProvider);
      if (mounted) {
        _snack(context.l10n.profileTimezoneChanged(timezoneLabel(picked)));
      }
    } catch (e) {
      if (mounted) _snack(context.l10n.profileTimezoneSaveFailed('$e'));
    }
  }

  /// "프로필 사진 변경" 3단계 흐름:
  ///   (1) 사진 선택(image_picker, 웹·모바일 공통)
  ///   (2) 원본 업로드(선택한 원본 이미지를 서버에 저장 — 진행 표시)
  ///   (3) 보이는 부분 편집(원형 표시 영역 팬·줌 → 확정 시 크롭 결과를 표시본으로 저장)
  /// 각 단계는 순서대로 이어지며, 중간 취소 가능.
  Future<void> _changePhoto(
    String? currentAvatarUrl,
    String? currentOriginalUrl,
  ) async {
    if (_uploadingPhoto) return;
    // 비동기 흐름 전반에서 쓰므로 번역 문자열은 미리 캡처(BuildContext 직접 참조 회피).
    final l10n = context.l10n;

    // (1) 사진 선택.
    final picker = ImagePicker();
    final XFile? picked;
    try {
      picked = await picker.pickImage(source: ImageSource.gallery);
    } catch (e) {
      _snack(l10n.photoLoadFailed('$e'));
      return;
    }
    if (picked == null) return; // 취소

    final bytes = await picked.readAsBytes();
    if (bytes.length > _maxOriginalBytes) {
      _snack(l10n.photoTooLargeOriginal);
      return;
    }

    // (2) 원본 업로드 — 진행 표시 다이얼로그.
    if (!mounted) return;
    final api = ref.read(apiClientProvider);
    final uploadedOriginal = await _runWithProgress<bool>(
      l10n.photoUploadingOriginal,
      () async {
        final original =
            await downscaleToMaxEdge(bytes, maxEdge: _maxOriginalEdgePx);
        if (original.length > _maxOriginalBytes) {
          throw Exception(l10n.photoTooLarge);
        }
        await api.postMultipart(
          '/users/me/photo/original',
          bytes: original,
          filename: 'avatar_original.png',
        );
        return true;
      },
    );
    if (uploadedOriginal != true) return; // 업로드 실패/취소

    // (3) 보이는 부분 편집(원형 표시 영역 팬·줌).
    if (!mounted) return;
    final Uint8List? cropped = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ProfilePhotoEditor(imageBytes: bytes),
      ),
    );
    if (cropped == null) {
      // 편집 취소: 원본은 이미 올라갔으므로 표시본만 새로고침해 일관성 유지.
      _refreshPhoto(currentAvatarUrl, currentOriginalUrl);
      _snack(l10n.photoEditCanceled);
      return;
    }

    setState(() => _uploadingPhoto = true);
    try {
      // 표시본 업로드 전 긴 변 ~1024px 다운스케일(크롭 결과는 보통 512이나 안전 가드).
      final resized = await downscaleToMaxEdge(cropped, maxEdge: _maxEdgePx);
      if (resized.length > _maxUploadBytes) {
        _snack(l10n.photoTooLargePickAnother);
        return;
      }
      await api.postMultipart(
        '/users/me/photo',
        bytes: resized,
        filename: 'avatar.png',
      );
      _refreshPhoto(currentAvatarUrl, currentOriginalUrl);
      _snack(l10n.photoChanged);
    } catch (e) {
      _snack(l10n.photoUploadFailed('$e'));
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  /// 사진 캐시(표시본·원본) 무효화 + /me 새로고침.
  void _refreshPhoto(String? avatarUrl, String? originalUrl) {
    if (avatarUrl != null) ref.invalidate(userPhotoProvider(avatarUrl));
    if (originalUrl != null) ref.invalidate(userPhotoProvider(originalUrl));
    ref.invalidate(meProvider);
  }

  /// 진행 다이얼로그를 띄운 채 [task]를 실행. 성공 시 결과, 실패 시 null 반환.
  Future<T?> _runWithProgress<T>(String label, Future<T> Function() task) async {
    // 실패 메시지는 비동기 이전에 캡처(BuildContext 교차 참조 회피).
    final l10n = context.l10n;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ProgressDialog(label: label),
    );
    try {
      final result = await task();
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      return result;
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) _snack(l10n.photoProgressUploadFailed('$e'));
      return null;
    }
  }

  Future<void> _removePhoto(String? avatarUrl, String? originalUrl) async {
    if (_uploadingPhoto) return;
    final l10n = context.l10n;
    setState(() => _uploadingPhoto = true);
    try {
      await ref.read(apiClientProvider).delete('/users/me/photo');
      _refreshPhoto(avatarUrl, originalUrl);
      _snack(l10n.photoDeleted);
    } catch (e) {
      _snack(l10n.photoDeleteFailed('$e'));
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  /// 원본은 그대로 두고 **보이는 영역(크기·위치)만** 다시 맞춰 표시본을 갱신.
  /// 새 사진을 고르지 않고, 서버에 저장된 원본을 받아 에디터를 다시 열어
  /// 크롭 결과만 `/users/me/photo`로 올린다(원본 재업로드 없음).
  Future<void> _recropPhoto(String? avatarUrl, String? originalUrl) async {
    if (_uploadingPhoto) return;
    final l10n = context.l10n;
    if (originalUrl == null) {
      _snack(l10n.photoRegisterFirst);
      return;
    }
    // (1) 저장된 원본 내려받기.
    final api = ref.read(apiClientProvider);
    final original = await _runWithProgress<Uint8List?>(
      l10n.photoLoadingOriginal,
      () => api.getBytes(originalUrl),
    );
    if (original == null || original.isEmpty) {
      if (mounted) _snack(l10n.photoOriginalLoadFailed);
      return;
    }
    // (2) 보이는 영역(크기·위치)만 재편집.
    if (!mounted) return;
    final Uint8List? cropped = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ProfilePhotoEditor(imageBytes: original),
      ),
    );
    if (cropped == null) return; // 취소: 기존 표시본 유지.

    // (3) 표시본만 업로드(원본은 그대로 재사용).
    setState(() => _uploadingPhoto = true);
    try {
      final resized = await downscaleToMaxEdge(cropped, maxEdge: _maxEdgePx);
      if (resized.length > _maxUploadBytes) {
        _snack(l10n.photoTooLarge);
        return;
      }
      await api.postMultipart(
        '/users/me/photo',
        bytes: resized,
        filename: 'avatar.png',
      );
      _refreshPhoto(avatarUrl, originalUrl);
      _snack(l10n.photoRecropDone);
    } catch (e) {
      _snack(l10n.photoRecropSaveFailed('$e'));
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  /// 저장된 원본 사진을 풀스크린으로 크게 보기. 원본 우선, 없으면 표시본 폴백.
  void _viewPhoto(String? avatarUrl, String? originalUrl) {
    final url = originalUrl ?? avatarUrl;
    if (url == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfilePhotoViewer(photoUrl: url),
      ),
    );
  }

  /// 아바타(카메라 배지) 탭 시트.
  /// 메인 버튼 2개: "프로필 사진 크게 보기"(사진 있을 때만), "프로필 사진 변경".
  /// 하단에 보조로 "사진 삭제"(사진 있을 때만).
  Future<void> _onAvatarTap(
    String nickname,
    String? avatarUrl,
    String? originalUrl,
  ) async {
    final hasPhoto = avatarUrl != null || originalUrl != null;
    final l10n = context.l10n;
    await showModalBottomSheet<void>(
      context: context,
      // 셸(하단 NavigationBar) 위로 띄워 nav 바와 겹치지 않게 한다.
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.zoom_out_map),
                title: Text(l10n.photoViewLarge),
                onTap: () {
                  Navigator.pop(ctx);
                  _viewPhoto(avatarUrl, originalUrl);
                },
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(l10n.photoChange),
              onTap: () {
                Navigator.pop(ctx);
                _changePhoto(avatarUrl, originalUrl);
              },
            ),
            // 원본이 있을 때만: 지금 사진 그대로 보이는 영역만 재조정.
            if (originalUrl != null)
              ListTile(
                leading: const Icon(Icons.crop),
                title: Text(l10n.photoRecropTitle),
                subtitle: Text(l10n.photoRecropSubtitle),
                onTap: () {
                  Navigator.pop(ctx);
                  _recropPhoto(avatarUrl, originalUrl);
                },
              ),
            if (hasPhoto) ...[
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.delete_outline,
                    color: Theme.of(ctx).colorScheme.error),
                title: Text(l10n.photoDelete,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () {
                  Navigator.pop(ctx);
                  _removePhoto(avatarUrl, originalUrl);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.profileTitle),
        actions: [
          if (!_editing)
            me.maybeWhen(
              data: (d) => IconButton(
                icon: const Icon(Icons.edit),
                onPressed: () {
                  _nickname.text = (d['nickname'] as String?) ?? '';
                  _legalName.text = (d['legal_name'] as String?) ?? '';
                  _bio.text = (d['bio'] as String?) ?? '';
                  _timezone = normalizeTimezone(d['timezone'] as String?);
                  setState(() => _editing = true);
                },
              ),
              orElse: () => const SizedBox.shrink(),
            ),
        ],
      ),
      body: me.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorRetry(
          message: l10n.profileLoadFailed('$e'),
          onRetry: () => ref.invalidate(meProvider),
        ),
        data: (d) {
          final nickname = (d['nickname'] as String?) ?? '';
          final legalName = (d['legal_name'] as String?) ?? '';
          final email = (d['email'] as String?) ?? '';
          final bio = (d['bio'] as String?) ?? '';
          final plan = (d['plan'] as String?) ?? 'free';
          final tz = (d['timezone'] as String?) ?? 'Asia/Seoul';
          final avatarUrl = d['avatar_url'] as String?;
          final originalUrl = d['avatar_original_url'] as String?;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Center(
                child: _EditableAvatar(
                  nickname: nickname,
                  avatarUrl: avatarUrl,
                  uploading: _uploadingPhoto,
                  onTap: () => _onAvatarTap(nickname, avatarUrl, originalUrl),
                ),
              ),
              const SizedBox(height: 20),
              if (_editing) ...[
                TextField(
                  controller: _nickname,
                  decoration: InputDecoration(labelText: l10n.profileNicknameLabel, border: const OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _legalName,
                  maxLength: 50,
                  decoration: InputDecoration(
                    labelText: l10n.profileLegalNameLabel,
                    hintText: l10n.profileLegalNameHint,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _bio,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 300,
                  decoration: InputDecoration(labelText: l10n.profileBioLabel, border: const OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final picked =
                        await showTimezonePicker(context, selected: _timezone);
                    if (picked != null) setState(() => _timezone = picked);
                  },
                  child: InputDecorator(
                    decoration: InputDecoration(
                        labelText: l10n.profileTimezoneEditLabel,
                        border: const OutlineInputBorder()),
                    child: Row(
                      children: [
                        Expanded(child: Text(timezoneLabel(_timezone))),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(
                              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(l10n.commonSave),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _saving ? null : () => setState(() => _editing = false),
                    child: Text(l10n.commonCancel),
                  ),
                ]),
              ] else ...[
                Center(
                    child: Text(nickname, style: Theme.of(context).textTheme.headlineSmall)),
                const SizedBox(height: 4),
                Center(
                    child: Text(email,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
                const SizedBox(height: 16),
                if (legalName.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.badge_outlined),
                    title: Text(l10n.profileLegalNameLabel),
                    subtitle: Text(legalName),
                  ),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(l10n.profileBioSectionTitle),
                  subtitle: Text(bio.isEmpty ? l10n.profileBioEmpty : bio),
                ),
                ListTile(
                  leading: const Icon(Icons.schedule),
                  title: Text(l10n.profileTimezoneTitle),
                  subtitle: Text(l10n.profileTimezoneSubtitle(timezoneLabel(tz))),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _changeTimezone(normalizeTimezone(tz)),
                ),
                ListTile(
                  leading: const Icon(Icons.workspace_premium_outlined),
                  title: Text(l10n.profilePlanTitle),
                  subtitle: Text(plan),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/billing'),
                ),
                ListTile(
                  leading: const Icon(Icons.settings),
                  title: Text(l10n.profileSettingsEntryTitle),
                  subtitle: Text(l10n.profileSettingsEntrySubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/settings'),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 업로드 진행 표시용 다이얼로그(스피너 + 라벨).
class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Row(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(label)),
        ],
      ),
    );
  }
}

/// 회원 탈퇴 강한 확인 다이얼로그.
/// 영구 삭제·복구 불가 경고를 보여주고, **오탈퇴 방지**로 "탈퇴" 글자를
/// 정확히 입력해야 탈퇴 버튼이 활성화된다. 확정 시 true를 pop한다.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _controller = TextEditingController();
  bool _matched = false;

  /// 사용자가 입력해야 하는 확인 문구(로케일별). didChangeDependencies에서 확정.
  String _confirmWord = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_evaluate);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _confirmWord = context.l10n.profileDeleteConfirmWord;
    _evaluate();
  }

  void _evaluate() {
    final ok = _controller.text.trim() == _confirmWord;
    if (ok != _matched) setState(() => _matched = ok);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      title: Text(l10n.profileDeleteConfirmTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.profileDeleteConfirmBody),
          const SizedBox(height: 16),
          Text(l10n.profileDeleteConfirmPrompt),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: l10n.profileDeleteConfirmWord,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: error),
          onPressed: _matched ? () => Navigator.pop(context, true) : null,
          child: Text(l10n.profileDeleteConfirmWord),
        ),
      ],
    );
  }
}

/// 탭하면 사진을 바꿀 수 있는 원형 프로필 아바타.
/// avatar_url이 있으면 헤더 인증 바이트(userPhotoProvider)로 원형 썸네일 표시,
/// 없으면 이니셜 아바타. 우하단에 카메라 배지, 업로드 중엔 스피너.
class _EditableAvatar extends ConsumerWidget {
  const _EditableAvatar({
    required this.nickname,
    required this.avatarUrl,
    required this.uploading,
    required this.onTap,
  });

  final String nickname;
  final String? avatarUrl;
  final bool uploading;
  final VoidCallback onTap;

  static const double _radius = 44;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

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
        avatar = Avatar(name: nickname, radius: _radius);
      }
    } else {
      avatar = Avatar(name: nickname, radius: _radius);
    }

    return Semantics(
      button: true,
      label: context.l10n.photoChange,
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
                child: Icon(Icons.photo_camera,
                    size: 16, color: scheme.onPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
