// ──────────────────────────────────────────────
// image_crop_util_test.dart
//
// dart:ui 기반 리사이즈/크롭 유틸 검증(웹·모바일 공통 로직).
//  - downscaleToMaxEdge: 큰 이미지는 긴 변이 maxEdge 이하로 줄어든다
//  - downscaleToMaxEdge: 작은 이미지는 원본 그대로 반환
//  - cropToSquarePng: 지정 영역을 정사각 PNG(outSize×outSize)로 출력
// ──────────────────────────────────────────────
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/features/profile/image_crop_util.dart';

/// width×height 단색([color], 기본 파랑) PNG 바이트를 생성.
Future<Uint8List> _makePng(int width, int height,
    [Color color = const Color(0xFF3366CC)]) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final pic = recorder.endRecording();
  final img = await pic.toImage(width, height);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// PNG를 디코드해 (x,y) 픽셀의 RGBA를 반환.
Future<({int r, int g, int b, int a})> _pixel(
    Uint8List png, int x, int y) async {
  final img = await decodeImageFromBytes(png);
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final w = img.width;
  final i = (y * w + x) * 4;
  final bytes = data!.buffer.asUint8List();
  img.dispose();
  return (r: bytes[i], g: bytes[i + 1], b: bytes[i + 2], a: bytes[i + 3]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('downscaleToMaxEdge: 큰 이미지는 긴 변이 maxEdge 이하', () async {
    final src = await _makePng(2000, 1000);
    final out = await downscaleToMaxEdge(src, maxEdge: 1024);
    final img = await decodeImageFromBytes(out);
    expect(img.width <= 1024, isTrue);
    expect(img.height <= 1024, isTrue);
    // 긴 변이 정확히 1024로 맞춰지고 비율 유지(2:1 → 1024:512).
    expect(img.width, 1024);
    expect(img.height, 512);
    img.dispose();
  });

  test('downscaleToMaxEdge: 작은 이미지는 원본 그대로', () async {
    final src = await _makePng(300, 200);
    final out = await downscaleToMaxEdge(src, maxEdge: 1024);
    expect(out, equals(src)); // 재인코딩 없이 동일 바이트
  });

  test('cropToSquarePng: 정사각 outSize PNG 출력', () async {
    final src = await _makePng(800, 600);
    final img = await decodeImageFromBytes(src);
    // 가운데 400x400 영역을 잘라 256 정사각으로.
    final png = await cropToSquarePng(
      img,
      const Rect.fromLTWH(200, 100, 400, 400),
      outSize: 256,
    );
    final cropped = await decodeImageFromBytes(png);
    expect(cropped.width, 256);
    expect(cropped.height, 256);
    img.dispose();
    cropped.dispose();
  });

  test('cropToSquarePng: 이미지 밖 여백은 흰색으로 채움(contain 저장)', () async {
    // 200x200 파랑 이미지. 요청 영역을 이미지보다 크게(전체 보임/여백) 잡는다:
    // 좌상단을 (-100,-100)부터 400x400 → 이미지(0..200)는 출력의 가운데 절반에만
    // 그려지고, 바깥쪽(특히 모서리)은 흰색 여백이어야 한다.
    final src = await _makePng(200, 200, const Color(0xFF0000FF));
    final img = await decodeImageFromBytes(src);
    final png = await cropToSquarePng(
      img,
      const Rect.fromLTWH(-100, -100, 400, 400),
      outSize: 100,
    );
    // 좌상단 모서리(여백) → 흰색.
    final corner = await _pixel(png, 2, 2);
    expect(corner.r, greaterThan(240));
    expect(corner.g, greaterThan(240));
    expect(corner.b, greaterThan(240));
    // 가운데(이미지 영역) → 파랑.
    final center = await _pixel(png, 50, 50);
    expect(center.b, greaterThan(200));
    expect(center.r, lessThan(60));
    img.dispose();
  });

  test('cropToSquarePng: 종횡비 유지(여백 영역에서 가로/세로 동일 스케일)', () async {
    // 100x100 이미지를 이미지 폭의 2배(200) 정사각 영역 가운데 배치 →
    // 출력 200px 중 이미지는 정확히 가운데 100px 정사각(찌그러짐 없음).
    final src = await _makePng(100, 100, const Color(0xFF00FF00));
    final img = await decodeImageFromBytes(src);
    final png = await cropToSquarePng(
      img,
      const Rect.fromLTWH(-50, -50, 200, 200),
      outSize: 200,
    );
    // 좌변 여백(가운데 높이) → 흰색, 안쪽 경계 직후 → 초록. 상하 대칭이어야.
    final leftMargin = await _pixel(png, 10, 100); // x<50: 여백
    expect(leftMargin.g, greaterThan(240));
    expect(leftMargin.r, greaterThan(240));
    final topMargin = await _pixel(png, 100, 10); // y<50: 여백
    expect(topMargin.g, greaterThan(240));
    expect(topMargin.r, greaterThan(240));
    // 정중앙 → 초록(이미지).
    final mid = await _pixel(png, 100, 100);
    expect(mid.g, greaterThan(200));
    expect(mid.r, lessThan(60));
    img.dispose();
  });
}
