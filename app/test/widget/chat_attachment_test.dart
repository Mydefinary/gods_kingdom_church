// ──────────────────────────────────────────────
// chat_attachment_test.dart
//
// IMP-03 사진/파일 첨부 위젯 테스트.
//
// 검증:
//  - 입력창 첨부(➕) 버튼 노출 → 탭하면 첨부 시트("사진" 항목) 표시
//  - "사진" 선택 → 업로드 성공 시 onUploaded(attachment_id) 콜백 호출
//  - 업로드 402 응답 시: 무료 요금제 안내(업그레이드 유도) 다이얼로그 표시
//  - 업로드 413 응답 시: 저장 공간 부족 안내 다이얼로그 표시
// ──────────────────────────────────────────────
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:church_app/core/api/api_client.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/features/chat/chat_attachment.dart';

import '../helpers/fake_api_client.dart';
import '../helpers/l10n_app.dart';

final _pngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x04,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x26, 0x93, 0x09, 0x29, 0x00, 0x00, 0x00,
  0x10, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x47, 0x0C, 0xC4, 0x71, 0x00, 0xAE, 0x93, 0x0F, 0xF1, 0xD0, 0x5F, 0x23,
  0x9E, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// 갤러리 선택을 흉내내는 mock 플랫폼: 항상 [_pngBytes] XFile 반환.
class _FakePickerPlatform extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    return XFile.fromData(_pngBytes, name: 'pick.png', mimeType: 'image/png');
  }

  // 앱은 앨범(다중) 선택 API(pickMultiImage)를 사용하므로 이 경로도 흉내낸다.
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    return [XFile.fromData(_pngBytes, name: 'pick.png', mimeType: 'image/png')];
  }
}

/// 업로드 동작을 제어하는 fake. status를 지정하면 그 상태의 ApiException을 던진다.
class _UploadApi extends FakeApiClient {
  _UploadApi({this.throwStatus, this.attachmentId = 'att_1'});
  final int? throwStatus;
  final String attachmentId;

  @override
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<int> bytes,
    required String filename,
    String field = 'file',
    String? contentType,
  }) async {
    if (throwStatus != null) throw ApiException(throwStatus!, 'gated');
    return {'attachment_id': attachmentId, 'mime': 'image/png', 'size': bytes.length};
  }
}

Widget _build(_UploadApi api, {void Function(List<String>)? onUploaded}) {
  return ProviderScope(
    overrides: [apiClientProvider.overrideWithValue(api)],
    child: L10nApp(
      home: Scaffold(
        body: ChatAttachButton(onUploaded: onUploaded ?? (_) {}),
      ),
    ),
  );
}

void main() {
  setUp(() {
    ImagePickerPlatform.instance = _FakePickerPlatform();
  });

  testWidgets('첨부 버튼 노출 + 탭하면 첨부 시트("사진") 표시', (tester) async {
    await tester.pumpWidget(_build(_UploadApi()));
    expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pumpAndSettle();
    expect(find.text('사진'), findsOneWidget);
  });

  testWidgets('사진 선택 → 업로드 성공 시 onUploaded(attachment_id) 호출', (tester) async {
    List<String>? got;
    final api = _UploadApi(attachmentId: 'att_42');
    await tester.pumpWidget(_build(api, onUploaded: (ids) => got = ids));

    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진'));
      // 선택→업로드 비동기 완료 대기.
      for (var i = 0; i < 10 && got == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
    });
    expect(got, ['att_42']);
  });

  testWidgets('402 응답 → 첨부 불가 안내 다이얼로그(결제 화면 진입 없음)', (tester) async {
    await tester.pumpWidget(_build(_UploadApi(throwStatus: 402)));

    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진'));
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();

    expect(find.text('첨부를 보낼 수 없어요'), findsOneWidget);
    expect(find.text('요금제 보기'), findsNothing);
  });

  testWidgets('413 응답 → 저장 공간 부족 안내 다이얼로그', (tester) async {
    await tester.pumpWidget(_build(_UploadApi(throwStatus: 413)));

    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진'));
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();

    expect(find.text('저장 공간이 부족해요'), findsOneWidget);
  });
}
