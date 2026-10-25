import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// 이미지 리사이즈/크롭 유틸 — `dart:ui`만 사용해 웹·모바일 모두 동작.
/// 외부 크롭 패키지(image_cropper 등) 없이 정사각 PNG를 생성한다.

/// 바이트를 디코드한다. 실패 시 예외.
Future<ui.Image> decodeImageFromBytes(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  return frame.image;
}

/// 긴 변이 [maxEdge]를 넘으면 비율 유지로 축소한 PNG 바이트를 반환.
/// 이미 작으면 원본 디코드 → PNG 재인코딩(투명/회전 정규화). 디코드 실패 시 원본 반환.
Future<Uint8List> downscaleToMaxEdge(Uint8List bytes, {int maxEdge = 1024}) async {
  ui.Image? src;
  try {
    src = await decodeImageFromBytes(bytes);
    final w = src.width, h = src.height;
    final longest = math.max(w, h);
    if (longest <= maxEdge) {
      // 작으면 원본 그대로 사용(불필요한 재인코딩 회피).
      return bytes;
    }
    final scale = maxEdge / longest;
    final tw = math.max(1, (w * scale).round());
    final th = math.max(1, (h * scale).round());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..isAntiAlias = true;
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble()),
      paint,
    );
    final picture = recorder.endRecording();
    final out = await picture.toImage(tw, th);
    final png = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    picture.dispose();
    return png!.buffer.asUint8List();
  } catch (_) {
    return bytes;
  } finally {
    src?.dispose();
  }
}

/// 원본 이미지에서 정사각 영역([srcRect], 원본 픽셀 좌표)을 잘라
/// [outSize]×[outSize] PNG로 출력한다.
///
/// 크롭 영역은 사용자가 InteractiveViewer 팬·줌으로 지정한 "보이는 영역"을
/// 원본 픽셀 좌표계로 환산해 전달한다.
///
/// [srcRect]는 이미지 경계를 벗어날 수 있다(전체 보임/여백 상태). 벗어난 부분은
/// [background] 색(기본 흰색)으로 채워, 원형 썸네일에 자연스러운 여백이 남게 한다.
/// 이미지와 겹치는 부분만 비율을 유지한 채 정확한 위치에 그려진다(역산 일치).
Future<Uint8List> cropToSquarePng(
  ui.Image src,
  Rect srcRect, {
  int outSize = 512,
  Color background = const Color(0xFFFFFFFF),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final outRect = Rect.fromLTWH(0, 0, outSize.toDouble(), outSize.toDouble());

  // 여백(이미지 밖) 영역을 채울 배경.
  canvas.drawRect(outRect, Paint()..color = background);

  // src→out 균일 스케일(정사각 매핑이므로 가로/세로 동일).
  final sw = srcRect.width;
  final sh = srcRect.height;
  if (sw > 0 && sh > 0) {
    final imgRect =
        Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble());
    // 실제로 그릴 수 있는 부분은 요청 영역과 이미지의 교집합뿐.
    final inter = srcRect.intersect(imgRect);
    if (inter.width > 0 && inter.height > 0) {
      final scaleX = outSize / sw;
      final scaleY = outSize / sh;
      // 교집합을 동일 스케일로 출력 좌표에 매핑(여백 위치 정확 유지).
      final dst = Rect.fromLTRB(
        (inter.left - srcRect.left) * scaleX,
        (inter.top - srcRect.top) * scaleY,
        (inter.right - srcRect.left) * scaleX,
        (inter.bottom - srcRect.top) * scaleY,
      );
      final paint = Paint()
        ..filterQuality = FilterQuality.high
        ..isAntiAlias = true;
      canvas.drawImageRect(src, inter, dst, paint);
    }
  }

  final picture = recorder.endRecording();
  final out = await picture.toImage(outSize, outSize);
  final png = await out.toByteData(format: ui.ImageByteFormat.png);
  out.dispose();
  picture.dispose();
  return png!.buffer.asUint8List();
}
