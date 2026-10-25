import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 저장된 프로필 "원본" 사진을 풀스크린으로 크게 보여주는 화면.
///
/// - 원형이 아니라 원본 전체가 보이도록 BoxFit.contain.
/// - InteractiveViewer로 확대/패닝 가능.
/// - 헤더 인증 바이트(userPhotoProvider)로 로딩.
/// - 원본(avatar_original_url)이 우선, 없으면 표시본(avatar_url) 폴백.
class ProfilePhotoViewer extends ConsumerWidget {
  const ProfilePhotoViewer({super.key, required this.photoUrl});

  /// 표시할 사진 경로(원본 우선). 예: "/users/{id}/photo/original".
  final String photoUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = ref.watch(userPhotoProvider(photoUrl));
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(context.l10n.photoViewerTitle),
      ),
      body: photo.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Text(context.l10n.photoViewerLoadFailed,
              style: const TextStyle(color: Colors.white70)),
        ),
        data: (Uint8List? bytes) {
          if (bytes == null || bytes.isEmpty) {
            return Center(
              child: Text(context.l10n.photoViewerEmpty,
                  style: const TextStyle(color: Colors.white70)),
            );
          }
          return Center(
            child: InteractiveViewer(
              minScale: 1.0,
              maxScale: 6.0,
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          );
        },
      ),
    );
  }
}
