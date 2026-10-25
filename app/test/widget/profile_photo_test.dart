// ──────────────────────────────────────────────
// profile_photo_test.dart
//
// 프로필 사진 업로드/표시 위젯 테스트.
//
// 검증:
//  - avatar_url 없을 때: 이니셜 아바타 + 카메라 배지 표시
//  - 아바타 탭 → 사진 선택/변경 바텀시트 표시
//  - avatar_url 있을 때: 헤더 인증 바이트로 원형 썸네일(Image) 표시 + 삭제 항목 노출
// ──────────────────────────────────────────────
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/features/profile/profile_screen.dart';

import '../helpers/fake_api_client.dart';
import '../helpers/l10n_app.dart';

/// 유효한 4x4 PNG (dart:ui 디코드 가능 — 편집기/다운스케일 경로 검증용).
final _pngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x04,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x26, 0x93, 0x09, 0x29, 0x00, 0x00, 0x00,
  0x10, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x47, 0x0C, 0xC4, 0x71, 0x00, 0xAE, 0x93, 0x0F, 0xF1, 0xD0, 0x5F, 0x23,
  0x9E, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
  0x82,
]);

class _AvatarFakeApi extends FakeApiClient {
  _AvatarFakeApi(this._me);
  final Map<String, dynamic> _me;

  /// 호출된 multipart 업로드 경로 기록(3단계 흐름 검증용).
  final List<String> multipartPaths = [];

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    if (path == '/me') return _me;
    return const {};
  }

  @override
  Future<Uint8List?> getBytes(String path) async => _pngBytes;

  @override
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<int> bytes,
    required String filename,
    String field = 'file',
    String? contentType,
  }) async {
    multipartPaths.add(path);
    return const {};
  }
}

/// 갤러리 선택을 흉내내는 mock 플랫폼: 항상 [_pngBytes] XFile 반환.
class _FakePickerPlatform extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    return XFile.fromData(_pngBytes, name: 'pick.png', mimeType: 'image/png');
  }
}

Widget _build(Map<String, dynamic> me, {_AvatarFakeApi? api}) {
  return ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(api ?? _AvatarFakeApi(me)),
    ],
    child: const L10nApp(home: ProfileScreen()),
  );
}

void main() {
  testWidgets('avatar_url 없으면 카메라 배지 + 이니셜 표시', (tester) async {
    await tester.pumpWidget(_build({
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'avatar_url': null,
    }));
    await tester.pumpAndSettle();

    // 카메라 배지 아이콘.
    expect(find.byIcon(Icons.photo_camera), findsOneWidget);
    // 사진이 없으므로 Image.memory(원형 썸네일)는 없어야 함.
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('사진 없을 때 시트: "변경"만, "크게 보기"·"삭제" 없음', (tester) async {
    await tester.pumpWidget(_build({
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'avatar_url': null,
      'avatar_original_url': null,
    }));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.photo_camera));
    await tester.pumpAndSettle();

    expect(find.text('프로필 사진 변경'), findsOneWidget);
    expect(find.text('프로필 사진 크게 보기'), findsNothing);
    expect(find.text('사진 삭제'), findsNothing);
  });

  testWidgets('사진 있을 때 시트: 2버튼(크게 보기·변경) + 삭제', (tester) async {
    await tester.pumpWidget(_build({
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'avatar_url': '/users/u1/photo',
      'avatar_original_url': '/users/u1/photo/original',
    }));
    await tester.pumpAndSettle();

    // 헤더 인증 바이트가 로드되어 Image.memory가 그려진다.
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.byIcon(Icons.photo_camera));
    await tester.pumpAndSettle();
    expect(find.text('프로필 사진 크게 보기'), findsOneWidget);
    expect(find.text('프로필 사진 변경'), findsOneWidget);
    expect(find.text('사진 삭제'), findsOneWidget);
  });

  testWidgets('"크게 보기" 탭 → 풀스크린 뷰어로 이동(원본 표시)', (tester) async {
    await tester.pumpWidget(_build({
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'avatar_url': '/users/u1/photo',
      'avatar_original_url': '/users/u1/photo/original',
    }));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.photo_camera));
    await tester.pumpAndSettle();
    await tester.tap(find.text('프로필 사진 크게 보기'));
    await tester.pumpAndSettle();

    // 뷰어 화면 진입: 앱바 제목 + 확대/패닝용 InteractiveViewer.
    expect(find.text('프로필 사진'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('"변경" 3단계: 선택 → 원본 업로드 → 편집 확정 → 표시본 업로드(순서)',
      (tester) async {
    // 편집 화면(정사각 뷰포트 + 안내/버튼)이 기본 800x600에서 7px 넘치므로 화면을 키운다.
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    ImagePickerPlatform.instance = _FakePickerPlatform();
    final api = _AvatarFakeApi({
      'id': 'u1',
      'nickname': '호아',
      'email': 'a@b.com',
      'bio': '',
      'plan': 'free',
      'timezone': 'Asia/Seoul',
      'avatar_url': null,
      'avatar_original_url': null,
    });
    await tester.pumpWidget(_build(const {}, api: api));
    await tester.pumpAndSettle();

    // 비동기 단계가 dart:ui 이미지 디코딩(원본 다운스케일·편집기 디코드·크롭 인코딩)을
    // 포함하므로 runAsync 안에서 실제 비동기를 진행시키며 pump한다.
    Future<void> settle() async {
      await tester.runAsync(() async {
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
    }

    // 시트 → "프로필 사진 변경" → (mock) 사진 선택 → 원본 업로드 진행.
    await tester.tap(find.byIcon(Icons.photo_camera));
    await tester.pumpAndSettle();
    await tester.tap(find.text('프로필 사진 변경'));
    await settle();

    // (2) 원본 업로드가 먼저 일어났는지 확인.
    expect(api.multipartPaths, ['/users/me/photo/original']);

    // (3) 편집 화면 진입 → "이 영역으로 저장" 확정.
    expect(find.text('이 영역으로 저장'), findsOneWidget);
    await tester.tap(find.text('이 영역으로 저장'));
    await settle();

    // 업로드 순서: 원본(/original) 먼저, 표시본(/photo) 다음.
    expect(api.multipartPaths, [
      '/users/me/photo/original',
      '/users/me/photo',
    ]);
  });
}
