import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/i18n/locale_controller.dart';
import 'image_crop_util.dart';

/// 웹·모바일 공통 자체 크롭 UI.
///
/// - 정사각 뷰포트 + 원형 마스크 오버레이로 "프로필에 보일 영역"을 표시.
/// - InteractiveViewer로 사진을 팬·줌하여 원하는 부분을 원 안에 맞춘다.
/// - 확정 시 뷰포트(정사각)에 보이는 영역을 원본 픽셀 좌표로 환산해 잘라
///   정사각 PNG로 반환한다. (원형 표시는 표시 단계에서 ClipOval로 처리)
///
/// 반환: 크롭된 정사각 PNG 바이트(취소 시 null).
class ProfilePhotoEditor extends StatefulWidget {
  const ProfilePhotoEditor({super.key, required this.imageBytes, this.outSize = 512});

  final Uint8List imageBytes;
  final int outSize;

  @override
  State<ProfilePhotoEditor> createState() => _ProfilePhotoEditorState();
}

class _ProfilePhotoEditorState extends State<ProfilePhotoEditor> {
  final _controller = TransformationController();
  ui.Image? _image;
  bool _processing = false;
  String? _error;

  /// 마지막으로 계산한 뷰포트 한 변(초기 변환 1회 적용 판정용).
  double? _initializedViewport;

  /// 최대 줌 배율(원형 마스크 기준 확대 한계).
  static const double _maxScale = 5.0;

  /// 현재 줌 배율(슬라이더 ↔ 핀치 동기화용).
  double _scale = 1.0;

  /// 초기 변환을 코드로 적용하는 동안 리스너 setState를 억제(빌드 중 setState 방지).
  bool _suppressListener = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransform);
    _load();
  }

  /// 핀치/팬으로 변환이 바뀌면 슬라이더 값을 동기화.
  void _onTransform() {
    if (_suppressListener || !mounted) return;
    final s = _controller.value.getMaxScaleOnAxis();
    if ((s - _scale).abs() > 1e-4) setState(() => _scale = s);
  }

  /// 뷰포트 중심을 기준으로 현재 팬을 보존하며 줌 배율을 [target]으로 설정.
  /// (슬라이더 조작용 — 핀치와 동일하게 중심 기준 확대/축소)
  void _zoomTo(double target, double viewport) {
    final cur = _controller.value.getMaxScaleOnAxis();
    if (cur <= 0) return;
    final k = target / cur;
    final c = viewport / 2;
    // 뷰포트 중심 c 기준 균일 스케일 행렬 A = scale(k) about c:
    //   x' = k·x + (1-k)·c
    final a = Matrix4.identity()
      ..setEntry(0, 0, k)
      ..setEntry(1, 1, k)
      ..setEntry(0, 3, (1 - k) * c)
      ..setEntry(1, 3, (1 - k) * c);
    _controller.value = a.multiplied(_controller.value);
  }

  /// 에디터에서 다룰 작업본의 긴 변 한계(px). 고해상도 원본을 이 크기로
  /// 다운스케일해 팬·줌 조작을 부드럽게 한다(최종 표시본은 별도 1024px).
  static const int _editEdgePx = 1600;

  Future<void> _load() async {
    try {
      // 고해상도면 긴 변 ~1600px로 다운스케일 후 디코드(조작 부드럽게).
      final work =
          await downscaleToMaxEdge(widget.imageBytes, maxEdge: _editEdgePx);
      final img = await decodeImageFromBytes(work);
      if (!mounted) return;
      setState(() => _image = img);
    } catch (e) {
      // 표시는 build에서 l10n으로 포맷(여기선 원인 문자열만 보관).
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// 자식(SizedBox=viewport)이 contain으로 그린 fitted 이미지의 크기.
  ({double w, double h}) _fittedSize(double viewport) {
    final img = _image!;
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();
    final fitScale = math.min(viewport / iw, viewport / ih);
    return (w: iw * fitScale, h: ih * fitScale);
  }

  /// 사진 전체(외접 사각형)가 원형 마스크 안에 들어가는 최소 InteractiveViewer
  /// 스케일. 원 지름 = viewport 이므로, fitted 이미지의 대각선이 지름 이하가
  /// 되도록 축소한다. 작은 안전 마진(0.98)을 둬 테두리에 닿지 않게 한다.
  double _minScaleFor(double viewport) {
    final f = _fittedSize(viewport);
    final diagonal = math.sqrt(f.w * f.w + f.h * f.h);
    if (diagonal <= 0) return 1.0;
    final s = (viewport / diagonal) * 0.98;
    // 1.0(=contain) 보다 커질 일은 없지만 안전 클램프.
    return math.min(1.0, s);
  }

  /// 사진 전체가 원 안에 보이도록 초기 변환을 1회 설정(레터박스 허용).
  /// InteractiveViewer 변환은 scene(자식 SizedBox) 기준이므로, 뷰포트 중심을
  /// 고정점으로 minScale 만큼 축소한다.
  void _ensureInitialTransform(double viewport) {
    if (_initializedViewport == viewport) return;
    _initializedViewport = viewport;
    final s = _minScaleFor(viewport);
    final c = viewport / 2;
    // 중심(c,c)을 기준으로 한 균일 스케일 행렬을 직접 구성:
    //   scene' = s·scene + (1-s)·c   (대각 s, 평행이동 (1-s)·c).
    final t = (1 - s) * c;
    final m = Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(1, 1, s)
      ..setEntry(0, 3, t)
      ..setEntry(1, 3, t);
    // 빌드 중 호출이므로 리스너의 setState를 억제하고 슬라이더 상태를 직접 갱신.
    _suppressListener = true;
    _controller.value = m;
    _suppressListener = false;
    _scale = s;
  }

  @override
  void dispose() {
    _controller.dispose();
    _image?.dispose();
    super.dispose();
  }

  /// 정사각 뷰포트(side=[viewport])에서 보이는 영역을 원본 픽셀 Rect로 환산.
  ///
  /// 레이아웃:
  ///  - 자식(이미지)은 BoxFit.contain으로 뷰포트에 맞춰 그려진다(=fittedSize).
  ///  - InteractiveViewer 변환행렬(scene→viewport)을 역변환해 뷰포트 네 모서리를
  ///    "fitted 이미지" 좌표로 옮기고, fitted→원본 스케일을 곱해 원본 픽셀로 환산.
  Rect _sourceRect(double viewport) {
    final img = _image!;
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();

    // contain: 이미지가 정사각 뷰포트에 들어가도록 한 fitted 크기.
    final fitScale = math.min(viewport / iw, viewport / ih);
    final fittedW = iw * fitScale;
    final fittedH = ih * fitScale;
    // 자식 위젯은 SizedBox(viewport)에서 Center로 정렬되므로 좌상단 오프셋.
    final offX = (viewport - fittedW) / 2;
    final offY = (viewport - fittedH) / 2;

    // 역변환: 뷰포트 좌표 → scene(자식 SizedBox) 좌표.
    final inv = Matrix4.inverted(_controller.value);
    final tl = MatrixUtils.transformPoint(inv, const Offset(0, 0));
    final br = MatrixUtils.transformPoint(inv, Offset(viewport, viewport));

    // scene 좌표 → fitted 이미지 좌표 → 원본 픽셀.
    double toImgX(double sx) => (sx - offX) / fitScale;
    double toImgY(double sy) => (sy - offY) / fitScale;

    // 보이는 원형 영역의 원본 픽셀 좌표(이미지 경계를 벗어날 수 있음 —
    // 전체 보임/여백 상태). 클램프하지 않고 그대로 넘겨, 저장 시 여백을
    // 흰색으로 채우게 한다(프리뷰=저장 일치).
    var l = toImgX(tl.dx);
    var t = toImgY(tl.dy);
    var r = toImgX(br.dx);
    var b = toImgY(br.dy);

    // 퇴화 방지(0폭/높이만 회피, 위치는 보존).
    if (r - l < 1e-3) r = l + 1e-3;
    if (b - t < 1e-3) b = t + 1e-3;
    return Rect.fromLTRB(l, t, r, b);
  }

  Future<void> _confirm(double viewport) async {
    if (_image == null || _processing) return;
    setState(() => _processing = true);
    try {
      final rect = _sourceRect(viewport);
      final png = await cropToSquarePng(_image!, rect, outSize: widget.outSize);
      if (mounted) Navigator.of(context).pop(png);
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.photoEditorCropFailed('$e'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(context.l10n.photoEditorTitle),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.l10n.photoEditorOpenFailed(_error!),
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center),
              ),
            )
          : _image == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(
                  builder: (context, constraints) {
                    // 정사각 크롭 뷰포트(반응형):
                    //  - 좌우/상하 여백을 둬 원이 화면 끝에 닿지 않게 한다.
                    //  - 컨트롤(안내문·슬라이더·버튼) 높이를 빼고 가용 폭/높이 중
                    //    작은 쪽에 맞춘다.
                    //  - 화면이 넓으면(웹/태블릿/데스크톱) 카드형으로 보이게 상한을
                    //    둬 원이 과도하게 커지지 않게 한다.
                    final isWide = constraints.maxWidth >= 600;
                    const hPad = 24.0; // 좌우 여백
                    const controlsH = 184.0; // 안내문+슬라이더+버튼 영역
                    final availW = constraints.maxWidth - hPad * 2;
                    final availH = constraints.maxHeight - controlsH;
                    final cap = isWide ? 360.0 : 440.0; // 과대 방지 상한
                    var side = math.min(availW, availH);
                    side = math.min(side, cap);
                    final viewport = math.max(160.0, side);
                    final minScale = _minScaleFor(viewport);
                    // 사진 전체가 원 안에 보이도록 초기 변환을 1회 설정
                    // (InteractiveViewer가 이 빌드에서 _controller.value를 읽기 전).
                    _ensureInitialTransform(viewport);
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            context.l10n.photoEditorHint,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 13),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: SizedBox(
                            width: viewport,
                            height: viewport,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // 팬·줌 가능한 이미지.
                                ClipRect(
                                  child: InteractiveViewer(
                                    transformationController: _controller,
                                    clipBehavior: Clip.none,
                                    // 사진 전체가 원 안에 들어가는 contain 수준까지
                                    // 줌아웃 허용(세로 사진도 전체 표시).
                                    minScale: minScale,
                                    maxScale: _maxScale,
                                    boundaryMargin: EdgeInsets.all(
                                        viewport * 2), // 여백/전체보임 팬 허용
                                    child: SizedBox(
                                      width: viewport,
                                      height: viewport,
                                      child: Center(
                                        child: RawImage(
                                          image: _image,
                                          // contain: 뷰포트에 맞춰 들어가게.
                                          fit: BoxFit.contain,
                                          width: viewport,
                                          height: viewport,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                // 원형 마스크 오버레이(바깥 어둡게 + 원 테두리).
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: _CircleMaskPainter(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        // 줌 슬라이더(작게 ↔ 크게). 핀치와 양방향 동기화.
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Row(
                            children: [
                              const Icon(Icons.image_outlined,
                                  size: 18, color: Colors.white54),
                              Expanded(
                                child: Slider(
                                  min: minScale,
                                  max: _maxScale,
                                  value: _scale.clamp(minScale, _maxScale),
                                  onChanged: _processing
                                      ? null
                                      : (v) => _zoomTo(v, viewport),
                                ),
                              ),
                              const Icon(Icons.image_outlined,
                                  size: 28, color: Colors.white54),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Colors.white54),
                                  ),
                                  onPressed: _processing
                                      ? null
                                      : () => Navigator.of(context).pop(),
                                  child: Text(context.l10n.commonCancel),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  onPressed:
                                      _processing ? null : () => _confirm(viewport),
                                  child: _processing
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2))
                                      : Text(context.l10n.photoEditorSaveThisArea),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
    );
  }
}

/// 정사각 영역 안에 원형 "보이는 창"을 표시하는 마스크 (바깥 어둡게 + 원 테두리).
class _CircleMaskPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = size.shortestSide / 2;
    final center = rect.center;

    // 바깥을 반투명 검정으로 덮고 원만 비운다(even-odd).
    final overlay = Path()
      ..addRect(rect)
      ..addOval(Rect.fromCircle(center: center, radius: radius))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(overlay, Paint()..color = Colors.black54);

    // 원 테두리.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
