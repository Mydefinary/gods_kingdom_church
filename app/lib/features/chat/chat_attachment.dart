// ──────────────────────────────────────────────
// chat_attachment.dart
//
// IMP-03 사진/파일 첨부 앱 UI.
//
//  - ChatAttachButton: 입력창의 ➕ 버튼. 탭하면 카카오톡식 첨부 시트(그리드)에서
//    "사진"을 고르면 갤러리에서 이미지를 선택 → POST /attachments(multipart) 업로드 →
//    attachment_id를 onUploaded 콜백으로 넘긴다(상위에서 image 메시지로 전송).
//  - 서버 게이팅 graceful 처리: 402(무료 요금제) → 업그레이드 유도 다이얼로그,
//    413(저장 공간 부족) → 안내 + 정리 유도, 그 외 → 일반 실패 + 재시도.
//  - 업로드 진행은 모달 다이얼로그(로딩)로 표시, 실패 시 재시도 버튼 제공.
//
//  - ChatImageAttachment: 채팅 버블 안의 이미지 표시. 헤더 인증 바이트
//    (userPhotoProvider('/attachments/{id}'))로 로딩, 탭하면 풀스크린 뷰어.
// ──────────────────────────────────────────────
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 입력창 좌측 첨부(➕) 버튼 + 첨부 시트 + 업로드/게이팅 처리.
///
/// 책임 분리: 업로드 성공 시 [onUploaded]에 attachment_id만 전달하고
/// 실제 메시지 전송은 호출 측(채팅방)이 담당한다(전송 흐름 재사용).
class ChatAttachButton extends ConsumerStatefulWidget {
  const ChatAttachButton({super.key, required this.onUploaded, this.enabled = true});

  /// 업로드 성공 → 성공한 attachment_id 목록 전달(1장=단일, 2~30장=앨범).
  final void Function(List<String> attachmentIds) onUploaded;
  final bool enabled;

  @override
  ConsumerState<ChatAttachButton> createState() => _ChatAttachButtonState();
}

/// 한 번에 보낼 수 있는 최대 사진 수(카카오톡식 앨범).
const int _maxPhotos = 30;

class _ChatAttachButtonState extends ConsumerState<ChatAttachButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: context.l10n.chatAttachTooltip,
      icon: const Icon(Icons.add_circle_outline),
      onPressed: widget.enabled && !_busy ? _openSheet : null,
    );
  }

  /// 카카오톡식 첨부 시트(그리드). 우선 "사진"만, 나머지는 후속 TODO.
  void _openSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: GridView.count(
            shrinkWrap: true,
            crossAxisCount: 4,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            children: [
              _AttachTile(
                icon: Icons.photo_outlined,
                label: context.l10n.chatAttachPhoto,
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickAndUpload();
                },
              ),
              // 후속(TODO): 카메라/파일/위치 등 — 준비 전까지 숨김.
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndUpload() async {
    final l10n = context.l10n;
    final List<XFile> picked;
    try {
      picked = await ImagePicker().pickMultiImage();
    } catch (e) {
      _snack(l10n.chatAttachPickFailed(e.toString()));
      return;
    }
    if (picked.isEmpty) return; // 취소/미선택
    var files = picked;
    if (files.length > _maxPhotos) {
      files = files.sublist(0, _maxPhotos); // 앞 30장만
      _snack(l10n.chatAttachAlbumMaxNotice);
    }
    await _uploadAll(files);
  }

  /// 다중 사진을 순차 업로드. 진행 표시("업로드 중 n/N")를 갱신하고,
  /// 개별 실패는 건너뛰며 성공 id만 모아 콜백에 넘긴다.
  /// - 402/413(게이팅)은 첫 감지 시 즉시 중단하고 해당 다이얼로그를 1회만 표시.
  /// - 전부 실패면 실패 스낵바(재시도), 일부 실패면 "N장 중 M장 실패" 안내.
  Future<void> _uploadAll(List<XFile> files) async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    final progress =
        ValueNotifier<String>(l10n.chatAttachUploadingProgress(1, files.length));
    _showProgress(progress);
    final ids = <String>[];
    var failed = 0;
    var gated = false;
    try {
      for (var i = 0; i < files.length; i++) {
        progress.value = l10n.chatAttachUploadingProgress(i + 1, files.length);
        final f = files[i];
        Uint8List bytes;
        try {
          bytes = await f.readAsBytes();
        } catch (_) {
          failed++;
          continue;
        }
        try {
          final res = await ref.read(apiClientProvider).postMultipart(
                '/attachments',
                bytes: bytes,
                filename: f.name,
                contentType: _mimeFor(f),
              );
          final id = res['attachment_id'] as String?;
          if (id == null || id.isEmpty) {
            failed++;
          } else {
            ids.add(id);
          }
        } on ApiException catch (e) {
          if (e.status == 402 || e.status == 413) {
            // 게이팅: 첫 감지 시 즉시 중단하고 다이얼로그 1회 표시.
            gated = true;
            _dismissProgress();
            if (e.status == 402) {
              _showUpgradeDialog();
            } else {
              _showQuotaDialog();
            }
            break;
          }
          failed++;
        } catch (_) {
          failed++;
        }
      }
    } finally {
      if (!gated) _dismissProgress();
      if (mounted) setState(() => _busy = false);
    }
    if (gated) return;
    if (ids.isEmpty) {
      _failAll(files, l10n.chatAttachUploadFailed);
      return;
    }
    if (failed > 0) {
      _snack(l10n.chatAttachAlbumPartialFail(files.length, failed));
    }
    widget.onUploaded(ids);
  }

  /// XFile의 mime을 결정: mimeType가 있으면 그걸, 없으면 확장자로 추론(폴백 jpeg).
  String _mimeFor(XFile f) {
    final m = f.mimeType;
    if (m != null && m.isNotEmpty) return m;
    final name = f.name.toLowerCase();
    final dot = name.lastIndexOf('.');
    final ext = dot >= 0 ? name.substring(dot + 1) : '';
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'heic':
      case 'heif':
        return 'image/heic';
      default:
        return 'image/jpeg';
    }
  }

  // ── 진행/안내 UI ─────────────────────────────────

  void _showProgress(ValueNotifier<String> progress) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 16),
          ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (_, v, _) => Text(v),
          ),
        ]),
      ),
    );
  }

  void _dismissProgress() {
    if (!mounted) return;
    final nav = Navigator.of(context, rootNavigator: true);
    if (nav.canPop()) nav.pop();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  /// 402: 무료 요금제 — 업그레이드 유도. 결제 화면(/billing) 진입점 연결.
  void _showUpgradeDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(context.l10n.chatAttachPaidTitle),
        content: Text(context.l10n.chatAttachPaidBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx), child: Text(context.l10n.commonClose)),
          FilledButton(
            onPressed: () {
              Navigator.pop(dCtx);
              context.push('/billing');
            },
            child: Text(context.l10n.chatAttachViewPlan),
          ),
        ],
      ),
    );
  }

  /// 413: 저장 공간 부족 — 정리 유도 + 업그레이드 진입점.
  void _showQuotaDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(context.l10n.chatAttachQuotaTitle),
        content: Text(context.l10n.chatAttachQuotaBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx), child: Text(context.l10n.commonClose)),
          FilledButton(
            onPressed: () {
              Navigator.pop(dCtx);
              context.push('/billing');
            },
            child: Text(context.l10n.chatAttachViewPlan),
          ),
        ],
      ),
    );
  }

  /// 전부 실패 — 같은 선택으로 재시도 가능.
  void _failAll(List<XFile> files, String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      duration: const Duration(seconds: 4),
      action: SnackBarAction(
          label: context.l10n.chatAttachRetry, onPressed: () => _uploadAll(files)),
    ));
  }
}

class _AttachTile extends StatelessWidget {
  const _AttachTile({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: fg),
          ),
          const SizedBox(height: 6),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg)),
        ],
      ),
    );
  }
}

/// 채팅 버블 안 이미지 표시. 헤더 인증 바이트(userPhotoProvider)로 로딩.
/// pending(낙관적 전송 중)이면 attachment_id가 비어 로딩 자리표시만 보여준다.
class ChatImageAttachment extends ConsumerWidget {
  const ChatImageAttachment({super.key, required this.attachmentId, this.pending = false});

  final String? attachmentId;
  final bool pending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    const maxW = 220.0;
    const maxH = 280.0;

    Widget placeholder(Widget child) => Container(
          width: maxW,
          height: 160,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: child,
        );

    final id = attachmentId;
    if (id == null || id.isEmpty) {
      return placeholder(const SizedBox(
          width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)));
    }

    final path = '/attachments/$id';
    final photo = ref.watch(userPhotoProvider(path));
    return photo.when(
      loading: () => placeholder(const SizedBox(
          width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      error: (e, st) => placeholder(Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant)),
      data: (Uint8List? bytes) {
        if (bytes == null || bytes.isEmpty) {
          return placeholder(Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant));
        }
        return GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => _ImageViewer(bytes: bytes),
          )),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: maxW, maxHeight: maxH),
              child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
        );
      },
    );
  }
}

/// 첨부 이미지 풀스크린 뷰어(확대/패닝).
class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.bytes});
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(context.l10n.chatAttachPhotoViewerTitle),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1.0,
          maxScale: 6.0,
          child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
        ),
      ),
    );
  }
}

/// 카카오톡식 앨범 그리드 버블. 1장=크게, 2~4장=2열, 5장+=3열.
/// 표시 칸을 넘으면 마지막 칸에 "+N" 오버레이. 셀 탭 시 좌우 스와이프 뷰어.
class ChatAlbumAttachment extends StatelessWidget {
  const ChatAlbumAttachment(
      {super.key, required this.attachmentIds, this.pending = false});

  final List<String> attachmentIds;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final ids = attachmentIds;
    if (ids.isEmpty) return const SizedBox.shrink();
    if (ids.length == 1) {
      return ChatImageAttachment(attachmentId: ids.first, pending: pending);
    }
    final cross = ids.length <= 4 ? 2 : 3;
    final maxCells = cross == 2 ? 4 : 9; // 2열=최대 4칸, 3열=최대 9칸
    final show = ids.length > maxCells ? maxCells : ids.length;
    final overflow = ids.length - show; // >0이면 마지막 칸에 +N

    const totalW = 240.0;
    const gap = 3.0;
    final cell = (totalW - gap * (cross - 1)) / cross;

    final tiles = <Widget>[
      for (var i = 0; i < show; i++)
        SizedBox(
          width: cell,
          height: cell,
          child: _AlbumCell(
            allIds: ids,
            index: i,
            overflowCount: (i == show - 1) ? overflow : 0,
          ),
        ),
    ];

    return SizedBox(
      width: totalW,
      child: Wrap(spacing: gap, runSpacing: gap, children: tiles),
    );
  }
}

/// 앨범 그리드 한 칸(정사각 크롭). 탭 시 해당 인덱스로 앨범 뷰어를 연다.
class _AlbumCell extends ConsumerWidget {
  const _AlbumCell(
      {required this.allIds, required this.index, this.overflowCount = 0});

  final List<String> allIds;
  final int index;
  final int overflowCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final id = allIds[index];

    Widget frame(Widget child) =>
        ClipRRect(borderRadius: BorderRadius.circular(6), child: child);
    Widget ph(Widget c) =>
        Container(color: scheme.surfaceContainerHighest, alignment: Alignment.center, child: c);

    final photo = ref.watch(userPhotoProvider('/attachments/$id'));
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _AlbumViewer(attachmentIds: allIds, initialIndex: index),
      )),
      child: frame(photo.when(
        loading: () => ph(const SizedBox(
            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
        error: (e, st) => ph(Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant)),
        data: (Uint8List? bytes) {
          if (bytes == null || bytes.isEmpty) {
            return ph(Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant));
          }
          return Stack(fit: StackFit.expand, children: [
            Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
            if (overflowCount > 0)
              Container(
                color: Colors.black54,
                alignment: Alignment.center,
                child: Text('+$overflowCount',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
              ),
          ]);
        },
      )),
    );
  }
}

/// 앨범 풀스크린 뷰어(좌우 스와이프 페이저). 상단에 "현재/전체" 카운터.
class _AlbumViewer extends StatefulWidget {
  const _AlbumViewer({required this.attachmentIds, this.initialIndex = 0});
  final List<String> attachmentIds;
  final int initialIndex;

  @override
  State<_AlbumViewer> createState() => _AlbumViewerState();
}

class _AlbumViewerState extends State<_AlbumViewer> {
  late final PageController _controller =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1} / ${widget.attachmentIds.length}'),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.attachmentIds.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => _AlbumPage(attachmentId: widget.attachmentIds[i]),
      ),
    );
  }
}

class _AlbumPage extends ConsumerWidget {
  const _AlbumPage({required this.attachmentId});
  final String attachmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = ref.watch(userPhotoProvider('/attachments/$attachmentId'));
    return photo.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, st) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48)),
      data: (Uint8List? bytes) {
        if (bytes == null || bytes.isEmpty) {
          return const Center(
              child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48));
        }
        return Center(
          child: InteractiveViewer(
            minScale: 1.0,
            maxScale: 6.0,
            child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        );
      },
    );
  }
}
