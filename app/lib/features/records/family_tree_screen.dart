import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import 'family_screen.dart';
import 'family_tree_layout.dart';
import 'records_providers.dart';

// ──────────────────────────────────────────────
// 색상 상수
//  성별은 색이 아닌 "도형"으로 구분(남=정사각형, 여=원, 미상=둥근사각).
//  카드는 흰 배경 + 검은 테두리. 색은 칩/선택 UI(시트)에서만 보조로 사용.
// ──────────────────────────────────────────────
const _colorMale = Color(0xFF1CA9E0); // 시트 칩 선택색(보조)
const _colorFemale = Color(0xFFEC1C8C); // 시트 칩 선택색(보조)

// 도형 카드 색/선
const _cardFill = Color(0xFFFFFFFF);
const _cardStroke = Color(0xFF222222);
const _cardSelfStroke = Color(0xFF1565C0); // 본인 강조 테두리색
const double _strokeNormal = 2.0;
const double _strokeSelf = 3.0;

// 도형(셀) 크기 — 레이아웃 계산기의 cardW/cardH와 동일해야 함.
// 이름·생일 텍스트를 도형 "안"에 넣으므로 도형을 크게 키우고, 셀은 도형과
// 같은 크기로 둔다(도형 중심 = 셀 중심 → 연결선 계산이 단순).
const double _boxW = 124; // 셀 가로 = 도형 + 좌우 여유
const double _boxH = 124; // 셀 세로 = 도형 + 상하 여유
const double _shapeD = 120.0; // 도형 지름/한 변 (이름+생일 2줄 수용)

// ──────────────────────────────────────────────
// 진입 위젯
// ──────────────────────────────────────────────
class FamilyTreeScreen extends ConsumerWidget {
  const FamilyTreeScreen({super.key, this.ownerId, this.ownerName});

  /// 공유받은 다른 사용자의 가계도를 열 때의 owner user_id(BL-11).
  /// null이면 본인 가계도(편집 가능). 값이 있으면 읽기 전용.
  final String? ownerId;

  /// 읽기 전용 모드에서 앱바 제목에 표시할 owner 이름(닉네임).
  final String? ownerName;

  /// 읽기 전용(공유받은 가계도) 여부.
  bool get _readOnly => ownerId != null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tree = _readOnly
        ? ref.watch(ownerFamilyTreeProvider(ownerId!))
        : ref.watch(familyTreeProvider);
    final mode = ref.watch(familyTreeLayoutModeProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(_readOnly
            ? context.l10n.familyTreeSharedTitle(
                ownerName ?? context.l10n.familyTreeSharedTitleFallback)
            : context.l10n.familyTreeTitle),
        actions: [
          // 레이아웃 모드 토글: 부부형 ↔ 족보형 (영속).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              child: SegmentedButton<FamilyTreeLayoutMode>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  ButtonSegment(
                    value: FamilyTreeLayoutMode.couple,
                    label: Text(context.l10n.familyTreeModeCouple),
                  ),
                  ButtonSegment(
                    value: FamilyTreeLayoutMode.lineage,
                    label: Text(context.l10n.familyTreeModeLineage),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: (s) => ref
                    .read(familyTreeLayoutModeProvider.notifier)
                    .setMode(s.first),
              ),
            ),
          ),
          if (!_readOnly) ...[
            IconButton(
              tooltip: context.l10n.familyTreeShareTooltip,
              icon: const Icon(Icons.share_outlined),
              onPressed: () => context.push('/records/family/shares'),
            ),
            IconButton(
              tooltip: context.l10n.familyTreeListTooltip,
              icon: const Icon(Icons.view_list_outlined),
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const FamilyScreen())),
            ),
          ],
        ],
      ),
      body: tree.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _readOnly
            ? _ShareUnavailable(error: e)
            : Center(
                child: Text(context.l10n.familyTreeLoadFailed(e.toString()),
                    textAlign: TextAlign.center)),
        data: (data) {
          final members = [
            for (final m in data['members'] as List)
              (m as Map).cast<String, dynamic>()
          ];
          final parentRels = [
            for (final r in data['parent_relations'] as List)
              (r as Map).cast<String, dynamic>()
          ];
          final spouseRels = [
            for (final s in data['spouse_relations'] as List)
              (s as Map).cast<String, dynamic>()
          ];

          if (members.isEmpty) {
            if (_readOnly) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(context.l10n.familyTreeSharedEmpty,
                      textAlign: TextAlign.center),
                ),
              );
            }
            return _EmptyFamily(onAdd: () => _showAddMemberSheet(context, ref));
          }

          // 웹·모바일 공통 네이티브 트리.
          return _FamilyTreeBody(
            members: members,
            parentRels: parentRels,
            spouseRels: spouseRels,
            mode: mode,
            readOnly: _readOnly,
            onRefresh: () {
              if (_readOnly) {
                ref.invalidate(ownerFamilyTreeProvider(ownerId!));
              } else {
                ref.invalidate(familyTreeProvider);
                ref.invalidate(upcomingBirthdaysProvider);
              }
            },
          );
        },
      ),
      floatingActionButton: _readOnly
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _showAddMemberSheet(context, ref),
              icon: const Icon(Icons.person_add),
              label: Text(context.l10n.familyTreeAddMember),
            ),
    );
  }

  Future<void> _showAddMemberSheet(BuildContext context, WidgetRef ref) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddMemberSheet(
        title: context.l10n.familyTreeNewMemberTitle,
        onSave: (name, gender, birthDate, calendar, leap) async {
          await ref.read(apiClientProvider).post('/family/members', {
            'name': name,
            'gender': gender,
            if (birthDate != null) 'birth_date': birthDate,
            'birth_calendar': calendar,
            'lunar_leap': leap,
          });
        },
      ),
    );
    if (saved == true) {
      ref.invalidate(familyTreeProvider);
      ref.invalidate(upcomingBirthdaysProvider);
    }
  }
}

// ──────────────────────────────────────────────
// 빈 상태
// ──────────────────────────────────────────────
class _EmptyFamily extends StatelessWidget {
  const _EmptyFamily({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.l10n.familyTreeEmpty,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.person_add),
              label: Text(context.l10n.familyTreeAddMember),
            ),
          ],
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────
// 공유받은 가계도 열람 불가(403/만료) 안내 (BL-11)
// ──────────────────────────────────────────────
class _ShareUnavailable extends StatelessWidget {
  const _ShareUnavailable({required this.error});
  final Object error;

  @override
  Widget build(BuildContext context) {
    // 서버는 grant 없음/만료/대상부재를 모두 403으로 통일한다(IDOR 방지).
    final isForbidden = error is ApiException && (error as ApiException).status == 403;
    final msg = isForbidden
        ? context.l10n.familyTreeShareForbidden
        : context.l10n.familyTreeShareLoadError;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline,
                size: 40, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(msg, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────
// 트리 본문 — 개인노드 기반 커스텀 레이아웃 + Stack(카드) + CustomPaint(선)
//
// 설계:
//  1. FamilyTreeLayout이 각 인물의 (x,y)를 계산 (세대=y행, 부부 인접, 자식 분기).
//  2. CustomPaint(_TreePainter)가 부부선·부모자식선을 그린다.
//  3. Stack에 Positioned(_PersonBox)로 카드를 배치.
//  4. 전체를 InteractiveViewer로 감싸 가로/세로 스크롤 + 핀치/휠 줌.
//
// 개인노드 기준이라 "이선경의 아버지"가 "호야의 아버지"로 섞이지 않는다.
// ──────────────────────────────────────────────
class _FamilyTreeBody extends StatefulWidget {
  const _FamilyTreeBody({
    required this.members,
    required this.parentRels,
    required this.spouseRels,
    required this.mode,
    required this.onRefresh,
    this.readOnly = false,
  });

  final List<Map<String, dynamic>> members;
  final List<Map<String, dynamic>> parentRels;
  final List<Map<String, dynamic>> spouseRels;
  final FamilyTreeLayoutMode mode;
  final VoidCallback onRefresh;
  final bool readOnly;

  @override
  State<_FamilyTreeBody> createState() => _FamilyTreeBodyState();
}

class _FamilyTreeBodyState extends State<_FamilyTreeBody> {
  late FamilyLayout _layout;
  late Map<String, Map<String, dynamic>> _memberById;
  final _viewerController = TransformationController();

  // 초기 표시 정렬을 1회만 적용하기 위한 플래그(레이아웃이 바뀌면 재정렬).
  bool _initialFitDone = false;

  // 줌 버튼/맞춤이 뷰포트 중심을 기준으로 동작하도록 LayoutBuilder에서 저장.
  Size? _viewport;

  // 트리 좌상단~중앙이 자연스럽게 보이도록 뷰포트에 맞춰 초기 변환을 건다.
  static const double _viewPad = 16.0; // 뷰포트 가장자리 패딩(px)

  @override
  void initState() {
    super.initState();
    _build();
  }

  @override
  void didUpdateWidget(_FamilyTreeBody old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode ||
        old.members != widget.members ||
        old.parentRels != widget.parentRels ||
        old.spouseRels != widget.spouseRels) {
      _initialFitDone = false; // 내용/모드 변경 시 재정렬.
    }
    _build();
  }

  // 뷰포트 크기를 받아 트리를 가로폭에 맞춰 축소(필요 시)하고 좌상단에 붙인다.
  void _applyInitialFit(Size viewport) {
    if (_initialFitDone) return;
    if (viewport.isEmpty || _layout.width <= 0 || _layout.height <= 0) return;

    final availW = viewport.width - _viewPad * 2;
    if (availW <= 0) return;
    // 가로폭 기준 fit(확대는 하지 않음 — 최대 1.0).
    var scale = availW / _layout.width;
    if (scale > 1.0) scale = 1.0;
    if (scale < 0.2) scale = 0.2; // minScale과 일치.

    // 콘텐츠 좌상단을 뷰포트 (pad, pad)에 위치.
    final m = Matrix4.identity()
      ..translateByDouble(_viewPad, _viewPad, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    _viewerController.value = m;
    _initialFitDone = true;
  }

  // 뷰포트 중심을 기준으로 현재 배율에 factor를 곱해 확대/축소(min/max 클램프).
  void _zoomBy(double factor) {
    final viewport = _viewport;
    if (viewport == null || viewport.isEmpty) return;
    final current = _viewerController.value.getMaxScaleOnAxis();
    final target = (current * factor).clamp(0.2, 3.0);
    if ((target - current).abs() < 1e-6) return;
    final c = Offset(viewport.width / 2, viewport.height / 2);
    final s = target / current;
    final m = _viewerController.value.clone()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(s, s, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
    setState(() => _viewerController.value = m);
  }

  // 초기 fit을 다시 계산해 적용(맞춤/리셋 버튼).
  void _resetFit() {
    final viewport = _viewport;
    if (viewport == null || viewport.isEmpty) return;
    setState(() {
      _initialFitDone = false;
      _applyInitialFit(viewport);
    });
  }

  @override
  void dispose() {
    _viewerController.dispose();
    super.dispose();
  }

  void _build() {
    _memberById = {
      for (final m in widget.members) m['id'] as String: m,
    };
    String? selfId;
    for (final m in widget.members) {
      if (m['is_self'] == true) {
        selfId = m['id'] as String;
        break;
      }
    }
    final memberIds = [for (final m in widget.members) m['id'] as String];
    // 형제/자식 출생 순서 정렬용 생년월일 맵 (id → birth_date).
    final birthDates = <String, String?>{
      for (final m in widget.members)
        m['id'] as String: m['birth_date'] as String?,
    };
    // 모드에 따라 배치 계산기만 분기 — 카드/연결선/시트/뷰어는 공통 재사용.
    _layout = switch (widget.mode) {
      FamilyTreeLayoutMode.couple => computeCoupleLayout(
          memberIds: memberIds,
          parentRels: widget.parentRels,
          spouseRels: widget.spouseRels,
          selfId: selfId,
          birthDates: birthDates,
          cardW: _boxW,
          cardH: _boxH,
        ),
      FamilyTreeLayoutMode.lineage => computeLineageLayout(
          memberIds: memberIds,
          parentRels: widget.parentRels,
          spouseRels: widget.spouseRels,
          selfId: selfId,
          birthDates: birthDates,
          cardW: _boxW,
          cardH: _boxH,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewport = constraints.biggest;
              // 레이아웃 확정 후(다음 프레임) 초기 표시를 트리 좌상단에 맞춘다.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                _applyInitialFit(constraints.biggest);
              });
              return Stack(
                children: [
                  InteractiveViewer(
                    transformationController: _viewerController,
                    constrained: false,
                    minScale: 0.2,
                    maxScale: 3.0,
                    scaleFactor: 600,
                    boundaryMargin: const EdgeInsets.all(80),
                    child: SizedBox(
                      width: _layout.width,
                      height: _layout.height,
                      child: Stack(
                        children: [
                          // 연결선 (카드 뒤).
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _TreePainter(_layout),
                            ),
                          ),
                          // 카드.
                          for (final entry in _layout.nodes.entries)
                            if (_memberById[entry.key] != null)
                              Positioned(
                                left: entry.value.x,
                                top: entry.value.y,
                                width: _boxW,
                                height: _boxH,
                                child: _PersonBox(
                                  member: _memberById[entry.key]!,
                                  onTap: () => _onBoxTap(context, entry.key),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                  // 줌 컨트롤(확대/축소/맞춤) — 뷰포트 위에 떠 있다(웹·모바일 공통).
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FloatingActionButton.small(
                          heroTag: 'ftZoomIn',
                          tooltip: context.l10n.familyTreeZoomIn,
                          onPressed: () => _zoomBy(1.2),
                          child: const Icon(Icons.add),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'ftZoomOut',
                          tooltip: context.l10n.familyTreeZoomOut,
                          onPressed: () => _zoomBy(1 / 1.2),
                          child: const Icon(Icons.remove),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'ftFit',
                          tooltip: context.l10n.familyTreeZoomReset,
                          onPressed: _resetFit,
                          child: const Icon(Icons.fit_screen_outlined),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 80),
            child: Text(
                widget.readOnly
                    ? context.l10n.familyTreeHintReadOnly
                    : context.l10n.familyTreeHintEditable,
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
      ],
    );
  }

  Future<void> _onBoxTap(BuildContext context, String memberId) async {
    final member = _memberById[memberId];
    if (member == null) return;
    if (widget.readOnly) {
      // 공유받은 가계도는 편집 대신 "이 사람이 나예요" 표시/해제만 제공.
      await _onReadOnlyBoxTap(context, member);
      return;
    }
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MemberActionSheet(
        member: member,
        allMembers: widget.members,
        spouseRels: widget.spouseRels,
        parentRels: widget.parentRels,
      ),
    );
    if (saved == true) widget.onRefresh();
  }

  // 읽기 전용(공유받은) 가계도에서 인물 탭 → 본인 표시/해제 액션 시트.
  Future<void> _onReadOnlyBoxTap(
      BuildContext context, Map<String, dynamic> member) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ClaimActionSheet(
        member: member,
        onClaimed: widget.onRefresh,
      ),
    );
  }
}

// ──────────────────────────────────────────────
// 공유받은 가계도 — "이 사람이 나예요" 표시/해제 시트 (IMP-54)
//   POST   /family/tree/{id}/claim  → 본인으로 표시
//   DELETE /family/tree/{id}/claim  → 표시 해제
// ──────────────────────────────────────────────
class _ClaimActionSheet extends ConsumerStatefulWidget {
  const _ClaimActionSheet({required this.member, required this.onClaimed});

  final Map<String, dynamic> member;
  final VoidCallback onClaimed;

  @override
  ConsumerState<_ClaimActionSheet> createState() => _ClaimActionSheetState();
}

class _ClaimActionSheetState extends ConsumerState<_ClaimActionSheet> {
  bool _loading = false;

  String get _id => widget.member['id'] as String;
  bool get _claimedByMe => widget.member['claimed_by_me'] == true;
  String get _name => (widget.member['name'] as String?) ?? '';

  Future<void> _toggle() async {
    setState(() => _loading = true);
    final api = ref.read(apiClientProvider);
    try {
      if (_claimedByMe) {
        await api.delete('/family/tree/$_id/claim');
      } else {
        await api.post('/family/tree/$_id/claim', {});
      }
      if (!mounted) return;
      Navigator.pop(context);
      widget.onClaimed();
    } on ApiException catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      // unclaim의 404는 이미 해제된 상태 → 조용히 새로고침.
      if (_claimedByMe && e.status == 404) {
        widget.onClaimed();
        return;
      }
      final msg = switch (e.status) {
        409 => context.l10n.familyShareClaimConflict,
        403 => context.l10n.familyTreeClaimForbidden,
        _ => context.l10n.familyTreeClaimFailed(e.message),
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.familyTreeClaimFailed(e.toString()))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_name.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(_name, style: theme.textTheme.titleMedium),
              ),
            const Divider(),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              )
            else
              ListTile(
                leading: Icon(_claimedByMe
                    ? Icons.person_remove_outlined
                    : Icons.how_to_reg_outlined),
                title: Text(_claimedByMe
                    ? context.l10n.familyTreeUnclaimSelf
                    : context.l10n.familyTreeClaimSelf),
                onTap: _toggle,
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────
// 연결선 페인터 — 부부선(가로) + 부모→자식선(세로 분기)
// ──────────────────────────────────────────────
class _TreePainter extends CustomPainter {
  _TreePainter(this.layout);

  final FamilyLayout layout;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF607D8B)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;

    final cardW = layout.cardW;
    final nodes = layout.nodes;

    // 이름/생일이 도형 "안"에 들어가므로 도형은 셀 정중앙에 그려진다.
    // 따라서 도형 중심 y = 셀 세로 중심(_boxH/2).
    const shapeCY = _boxH / 2; // 셀 내 도형 중심의 세로 오프셋

    double cx(TreeNode n) => n.x + cardW / 2;
    double cyShape(TreeNode n) => n.y + shapeCY;

    // ── 부부선: 두 카드 도형 사이 가로 직선 ──────────────
    for (final s in layout.spouseLinks) {
      final a = nodes[s.aId];
      final b = nodes[s.bId];
      if (a == null || b == null) continue;
      // 같은 행(같은 y)일 때만 직선 부부선.
      if ((a.y - b.y).abs() > 0.5) continue;
      final left = a.x < b.x ? a : b;
      final right = a.x < b.x ? b : a;
      final y = cyShape(left);
      final x1 = left.x + cardW / 2 + _shapeD / 2; // 왼쪽 도형 안쪽(오른) 가장자리
      final x2 = right.x + cardW / 2 - _shapeD / 2; // 오른쪽 도형 안쪽(왼) 가장자리
      if (x2 <= x1) continue; // 도형이 겹칠 만큼 가까우면 부부선 생략(삐침 방지)
      canvas.drawLine(Offset(x1, y), Offset(x2, y), paint);
    }

    // ── 부모→자식선 (직각 orthogonal, 부모 단위별 분기) ──────────
    // 같은 부모집합(부부/단독)을 공유하는 자식들을 한 묶음으로 모아,
    //   ① 부부선 중점에서 세로 트렁크를 한 줄 내리고
    //   ② 모든 자식 위쪽에 가로 버스를 한 줄 깐 뒤
    //   ③ 각 자식 상단 중앙으로 세로로 떨어뜨린다 (ㅜ/├/└ 직각).
    // 자식이 1명이면 트렁크→버스 없이 곧장 직각 연결.
    //
    // 부모집합 키: 정렬된 부모 id 들을 join. (양가 부모 미혼합 보장)
    final childrenByParents = <String, List<String>>{};
    final parentSetById = <String, List<String>>{};
    final parentsByChild = <String, List<String>>{};
    for (final l in layout.parentLinks) {
      if (nodes[l.parentId] == null || nodes[l.childId] == null) continue;
      parentsByChild.putIfAbsent(l.childId, () => []).add(l.parentId);
    }
    parentsByChild.forEach((childId, parents) {
      final sorted = [...parents]..sort();
      final key = sorted.join('+');
      parentSetById[key] = sorted;
      childrenByParents.putIfAbsent(key, () => []).add(childId);
    });

    // 부모집합 → 출발점(부부선 중점 또는 단독 도형 중심) 계산.
    //
    // 트렁크(자식 세로선)는 두 부모 "도형 중심"의 정확한 평균(중점)에서 내린다.
    // 부부 가로선도 같은 중점에서 교차하므로(가로선은 두 도형 중심을 잇는 선),
    // 트렁크와 부부선이 정확히 한 점에서 만난다. (한부모면 그 도형 중심.)
    //
    // 도형 중심 x = 셀좌상단 x + cardW/2 (셀 박스 중심이 아니라 실제 그려지는
    // 도형의 가로 중심과 동일 — 도형은 셀 가로 정중앙에 그려진다).
    // 반환: (출발점, 부부여부). 부부면 트렁크를 부부 가로선(=도형 중심 높이)의
    // 중점에서 바로 내려, 가로선과 T자로 만나게 한다. 한부모면 도형 중심.
    ({Offset origin, bool isCouple}) originForParents(List<String> parents) {
      final sameRow = <String>[];
      final firstY = nodes[parents.first]!.y;
      for (final p in parents) {
        if ((nodes[p]!.y - firstY).abs() < 0.5) sameRow.add(p);
      }
      if (sameRow.length >= 2) {
        sameRow.sort((p, q) => nodes[p]!.x.compareTo(nodes[q]!.x));
        final l = nodes[sameRow.first]!;
        final r = nodes[sameRow.last]!;
        // 두 부모 도형 중심 x의 정확한 평균(중점), y는 부부 가로선 높이(도형 중심).
        final midX = (cx(l) + cx(r)) / 2;
        return (origin: Offset(midX, cyShape(l)), isCouple: true);
      }
      final p = nodes[parents.first]!;
      return (origin: Offset(cx(p), cyShape(p)), isCouple: false);
    }

    // 트렁크와 자식 도형 상단 사이에 두는 가로 버스의 "도형으로부터의 간격".
    // 버스를 허공의 중점이 아니라 자식 도형 바로 위(이 간격만큼)에 두어,
    // 자식이 부모와 여러 티어 떨어져 있어도 분기선이 자식 가까이에서 꺾여
    // 도형 상단 중앙에 확실히 접하게 한다(허공에서 끊겨 보이는 현상 제거).
    const double busGap = 28.0;

    childrenByParents.forEach((key, childIds) {
      final parents = parentSetById[key]!;
      final originInfo = originForParents(parents);
      final origin = originInfo.origin;
      final isCouple = originInfo.isCouple;

      // 자식들을 "부모 위쪽(=origin보다 작은 y)"과 "아래쪽"으로 분리.
      // 같은 묶음 내 자식들은 보통 같은 방향이지만, 섞여도 각자 처리.
      for (final dir in const [-1, 1]) {
        final group = <String>[];
        for (final c in childIds) {
          final child = nodes[c]!;
          final below = child.y >= origin.dy; // 아래쪽이면 true
          if ((dir == 1) == below) group.add(c);
        }
        if (group.isEmpty) continue;

        // 각 자식의 "접점"(도형 상/하단 중앙)을 먼저 확정한다.
        //   접점 x = 도형 가로 중심, 접점 y = 자식 도형의 부모쪽 가장자리.
        // 라우팅이 어떻게 꺾이든 이 점에 반드시 닿도록 보장한다.
        final contacts = <String, Offset>{};
        for (final c in group) {
          final child = nodes[c]!;
          final edgeY = dir == 1
              ? cyShape(child) - _shapeD / 2 // 자식 도형 상단(부모가 위)
              : cyShape(child) + _shapeD / 2; // 자식 도형 하단(부모가 아래)
          contacts[c] = Offset(cx(child), edgeY);
        }

        // 트렁크(자식 세로선) 출발 y.
        //  * 부부: 부부 가로선 높이(=도형 중심 y = origin.dy)에서 바로 시작 →
        //    두 도형 사이 간격을 지나는 트렁크가 가로선과 그 중점에서 T자로 만난다.
        //  * 한부모: 도형의 자식쪽 가장자리(상/하단 중앙)에서 시작.
        final originEdgeY = isCouple
            ? origin.dy
            : (dir == 1 ? origin.dy + _shapeD / 2 : origin.dy - _shapeD / 2);

        // 가장 가까운(부모쪽) 자식 접점 — 버스를 이 자식 도형 바로 위/아래에 둔다.
        double nearestContactY = dir == 1 ? double.infinity : -double.infinity;
        for (final c in group) {
          final y = contacts[c]!.dy;
          if (dir == 1) {
            if (y < nearestContactY) nearestContactY = y;
          } else {
            if (y > nearestContactY) nearestContactY = y;
          }
        }

        // 버스 높이: 가장 가까운 자식 도형에서 busGap 만큼 부모쪽으로 띄운 위치.
        // 단, 부모 가장자리를 넘어가지 않도록 클램프(부모와 자식이 인접한 경우).
        var busY = dir == 1
            ? nearestContactY - busGap
            : nearestContactY + busGap;
        if (dir == 1) {
          if (busY < originEdgeY) busY = (originEdgeY + nearestContactY) / 2;
        } else {
          if (busY > originEdgeY) busY = (originEdgeY + nearestContactY) / 2;
        }

        // ① 트렁크: 부모 가장자리 → 버스 (origin x 수직).
        canvas.drawLine(
          Offset(origin.dx, originEdgeY),
          Offset(origin.dx, busY),
          paint,
        );

        // ② 가로 버스: 트렁크 x ~ 모든 자식 접점 x 를 잇는다.
        //    자식이 1명이라도 x가 트렁크와 다르면(중심 부부 멤버 등) 가로로 이어
        //    꺾인 직각 경로가 자식 위까지 도달하게 한다.
        double minX = origin.dx, maxX = origin.dx;
        for (final c in group) {
          final childX = contacts[c]!.dx;
          if (childX < minX) minX = childX;
          if (childX > maxX) maxX = childX;
        }
        if (maxX - minX > 0.5) {
          canvas.drawLine(Offset(minX, busY), Offset(maxX, busY), paint);
        }

        // ③ 각 자식: 버스 → 자식 도형 상/하단 중앙(접점)으로 수직 직각 분기.
        //    버스가 자식 도형 바로 위에 있으므로 이 수직선은 항상 접점에 닿는다.
        for (final c in group) {
          final contact = contacts[c]!;
          canvas.drawLine(
            Offset(contact.dx, busY),
            contact,
            paint,
          );
        }
      }
    });
  }

  @override
  bool shouldRepaint(covariant _TreePainter oldDelegate) =>
      oldDelegate.layout != layout;
}

/// 테스트 전용: 부모→자식 연결선 페인터를 생성한다.
/// (좌표/접점 라우팅 검증용 — `_TreePainter`는 private이므로 노출.)
@visibleForTesting
CustomPainter debugTreePainter(FamilyLayout layout) => _TreePainter(layout);

/// 테스트 전용: 도형(셀) 한 변/지름.
@visibleForTesting
const double debugShapeDiameter = _shapeD;

/// 테스트 전용: 셀 박스 가로/세로.
@visibleForTesting
const double debugBoxW = _boxW;
@visibleForTesting
const double debugBoxH = _boxH;

// ──────────────────────────────────────────────
// 성별 도형 종류 (색이 아닌 형태로 구분)
//   남성 = 정사각형, 여성 = 원, 미상 = 둥근 사각형.
// ──────────────────────────────────────────────
enum _ShapeKind { square, circle, rounded }

_ShapeKind _shapeForGender(String? gender) {
  if (gender == 'M') return _ShapeKind.square;
  if (gender == 'F') return _ShapeKind.circle;
  return _ShapeKind.rounded;
}

// ──────────────────────────────────────────────
// 인물 카드 위젯 — 성별 도형(흰 배경+검은 테두리) + 도형 아래 이름/생일
//   본인(is_self)은 강조 테두리(굵게/강조색) + 이름에 "(나)".
//   사진이 있으면 도형 모양으로 클립해 채운다.
// ──────────────────────────────────────────────
class _PersonBox extends ConsumerWidget {
  const _PersonBox({required this.member, required this.onTap});

  final Map<String, dynamic> member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gender = member['gender'] as String?;
    final isSelf = member['is_self'] == true;
    final claimedByMe = member['claimed_by_me'] == true;
    final photoUrl = member['photo_url'] as String?;
    final kind = _shapeForGender(gender);

    final birth = member['birth_date'] as String?;
    final calSuffix = member['birth_calendar'] == 'lunar' ? '(-)' : '(+)';

    // 사진(있으면) 바이트를 받아 도형 내부 상단 작은 원형 썸네일로 표시.
    Uint8List? photoBytes;
    if (photoUrl != null) {
      final photoAsync = ref.watch(memberPhotoProvider(photoUrl));
      photoBytes = photoAsync.maybeWhen(
        data: (bytes) => (bytes != null && bytes.isNotEmpty) ? bytes : null,
        orElse: () => null,
      );
    }

    // 도형별 텍스트 안전 영역(내부 패딩 + 폭 제한).
    //  - 원(여): 모서리 잘림 방지 위해 가로 패딩을 더 크게, 폭을 지름의 ~0.7로 제한.
    //  - 정사각/둥근사각: 일반 패딩.
    final isCircle = kind == _ShapeKind.circle;
    final EdgeInsets contentPad = isCircle
        ? const EdgeInsets.symmetric(horizontal: 18, vertical: 14)
        : const EdgeInsets.symmetric(horizontal: 10, vertical: 10);
    final double textMaxW =
        isCircle ? _shapeD * 0.7 : _shapeD - contentPad.horizontal;

    // 도형 내부 콘텐츠(중앙 정렬): [사진?] 이름(굵게) + 생일(작게).
    // 본인 노드는 보통 서버가 이름을 동기화하지만, 비어 있으면 대체 표시.
    final rawName = (member['name'] as String?) ?? '';
    final displayName = (rawName.isEmpty && isSelf)
        ? context.l10n.familyTreeSelfFallback
        : rawName;
    final nameText = Text(
      '$displayName${isSelf ? context.l10n.familySelfSuffix : ''}',
      style: TextStyle(
        color: _cardStroke,
        fontWeight: FontWeight.w700,
        fontSize: 13,
        height: 1.1,
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
    );

    final children = <Widget>[];
    if (photoBytes != null) {
      // 사진이 있으면 상단에 작은 원형 썸네일 + 이름(생일 생략으로 빡빡함 완화).
      children.add(ClipOval(
        child: Image.memory(
          photoBytes,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      ));
      children.add(const SizedBox(height: 4));
      children.add(ConstrainedBox(
        constraints: BoxConstraints(maxWidth: textMaxW),
        child: nameText,
      ));
    } else {
      // 사진 없으면 이름 + 생일 텍스트.
      children.add(ConstrainedBox(
        constraints: BoxConstraints(maxWidth: textMaxW),
        child: nameText,
      ));
      if (birth != null) {
        children.add(const SizedBox(height: 3));
        children.add(ConstrainedBox(
          constraints: BoxConstraints(maxWidth: textMaxW),
          child: Text(
            '$birth$calSuffix',
            style: const TextStyle(
              color: Color(0xFF555555),
              fontSize: 10,
              height: 1.1,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ));
      }
    }

    final inner = Padding(
      padding: contentPad,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: children,
      ),
    );

    final shape = _GenderShape(
      kind: kind,
      isSelf: isSelf,
      size: _shapeD,
      child: inner,
    );

    // '나'(claimed_by_me) 배지 — is_self(파란 테두리 + "(나)")와 구분되는
    // 별도 색(tertiary) 코너 배지로 우상단에 겹쳐 표시(IMP-54).
    final claimBadge = claimedByMe
        ? Positioned(
            top: 6,
            right: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.tertiary,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white, width: 1),
              ),
              child: Text(
                context.l10n.familyTreeClaimedBadge,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onTertiary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
          )
        : null;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: _boxW,
        height: _boxH,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(child: shape),
            if (claimBadge != null) claimBadge,
          ],
        ),
      ),
    );
  }
}

/// 성별 도형 자체 (흰 배경 + 검은/강조 테두리, 내부에 사진 옵션).
class _GenderShape extends StatelessWidget {
  const _GenderShape({
    required this.kind,
    required this.isSelf,
    required this.size,
    this.child,
  });

  final _ShapeKind kind;
  final bool isSelf;
  final double size;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final stroke = isSelf ? _cardSelfStroke : _cardStroke;
    final strokeW = isSelf ? _strokeSelf : _strokeNormal;

    final BoxShape boxShape =
        kind == _ShapeKind.circle ? BoxShape.circle : BoxShape.rectangle;
    final BorderRadius? radius = switch (kind) {
      _ShapeKind.square => BorderRadius.zero,
      _ShapeKind.rounded => BorderRadius.circular(size * 0.28),
      _ShapeKind.circle => null,
    };

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _cardFill,
        shape: boxShape,
        borderRadius: radius,
        border: Border.all(color: stroke, width: strokeW),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(28),
            blurRadius: 3,
            offset: const Offset(0, 1.5),
          ),
        ],
      ),
      child: child,
    );
  }
}

// ──────────────────────────────────────────────
// 인물 액션 바텀시트
// ──────────────────────────────────────────────
class _MemberActionSheet extends ConsumerStatefulWidget {
  const _MemberActionSheet({
    required this.member,
    required this.allMembers,
    required this.spouseRels,
    required this.parentRels,
  });

  final Map<String, dynamic> member;
  final List<Map<String, dynamic>> allMembers;
  final List<Map<String, dynamic>> spouseRels;
  final List<Map<String, dynamic>> parentRels;

  @override
  ConsumerState<_MemberActionSheet> createState() => _MemberActionSheetState();
}

class _MemberActionSheetState extends ConsumerState<_MemberActionSheet> {
  bool _loading = false;

  String get _name => widget.member['name'] as String;
  String get _id => widget.member['id'] as String;
  String? get _photoUrl => widget.member['photo_url'] as String?;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _loading = true);
    try {
      await action();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.familyTreeError(e.toString()))));
        setState(() => _loading = false);
      }
    }
  }

  // ── 사진 변경 ──────────────────────────────
  Future<void> _changePhoto() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    if (!mounted) return;

    setState(() => _loading = true);
    try {
      final bytes = await picked.readAsBytes();
      final filename = picked.name.isNotEmpty ? picked.name : 'photo.jpg';
      await ref.read(apiClientProvider).postMultipart(
        '/family/members/$_id/photo',
        bytes: bytes,
        filename: filename,
      );
      if (_photoUrl != null) {
        ref.invalidate(memberPhotoProvider(_photoUrl!));
      }
      ref.invalidate(familyTreeProvider);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.familyTreePhotoUploadFailed(e.toString()))));
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 0,
        right: 0,
        top: 0,
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(_name, style: theme.textTheme.titleMedium),
          ),
          const Divider(),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            )
          else ...[
            ListTile(
              leading: const Icon(Icons.favorite_border),
              title: Text(context.l10n.familyTreeAddSpouse),
              onTap: () => _openSpouseAdd(context),
            ),
            ListTile(
              leading: const Icon(Icons.child_care),
              title: Text(context.l10n.familyTreeAddChild),
              onTap: () => _openChildAdd(context),
            ),
            ListTile(
              leading: const Icon(Icons.group_outlined),
              title: Text(context.l10n.familyTreeAddSibling),
              onTap: () => _openSiblingAdd(context),
            ),
            ListTile(
              leading: const Icon(Icons.escalator_warning),
              title: Text(context.l10n.familyTreeAddParent),
              onTap: () => _openParentAdd(context),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(context.l10n.familyTreeChangePhoto),
              onTap: _changePhoto,
            ),
            if (_photoUrl != null)
              ListTile(
                leading: Icon(Icons.hide_image_outlined,
                    color: theme.colorScheme.error),
                title: Text(context.l10n.familyTreeDeletePhoto,
                    style: TextStyle(color: theme.colorScheme.error)),
                onTap: () => _run(() async {
                  await ref
                      .read(apiClientProvider)
                      .delete('/family/members/$_id/photo');
                  ref.invalidate(memberPhotoProvider(_photoUrl!));
                  ref.invalidate(familyTreeProvider);
                }),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(context.l10n.familyTreeEditInfo),
              onTap: () => _openEdit(context),
            ),
            ListTile(
              leading:
                  Icon(Icons.delete_outline, color: theme.colorScheme.error),
              title: Text(context.l10n.familyTreeDelete,
                  style: TextStyle(color: theme.colorScheme.error)),
              onTap: () => _confirmDelete(context),
            ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  // ── 배우자 추가 ──────────────────────────────
  Future<void> _openSpouseAdd(BuildContext context) async {
    final api = ref.read(apiClientProvider);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _RelationAddSheet(
        title: context.l10n.familyTreeAddSpouseTitle(_name),
        allMembers: widget.allMembers,
        excludeId: _id,
        showSpouseParentCheckbox: false,
        onSaveNew: (name, gender, birthDate, calendar, leap, p1, p2) async {
          final newM = await api.post('/family/members', {
            'name': name,
            'gender': gender,
            if (birthDate != null) 'birth_date': birthDate,
            'birth_calendar': calendar,
            'lunar_leap': leap,
          });
          await api.post('/family/relations', {
            'kind': 'spouse',
            'from_id': _id,
            'to_id': newM['id'],
          });
        },
        onSaveExisting: (existingId, p1, p2) async {
          await api.post('/family/relations', {
            'kind': 'spouse',
            'from_id': _id,
            'to_id': existingId,
          });
        },
      ),
    );
    if (result == true && context.mounted) {
      Navigator.pop(context, true);
    }
  }

  // ── 자녀 추가 ──────────────────────────────
  Future<void> _openChildAdd(BuildContext context) async {
    final mySpouseIds = <String>[];
    for (final s in widget.spouseRels) {
      final a = s['a_id'] as String?;
      final b = s['b_id'] as String?;
      if (a == _id && b != null) mySpouseIds.add(b);
      if (b == _id && a != null) mySpouseIds.add(a);
    }

    final api = ref.read(apiClientProvider);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _RelationAddSheet(
        title: context.l10n.familyTreeAddChildTitle(_name),
        allMembers: widget.allMembers,
        excludeId: _id,
        showSpouseParentCheckbox: mySpouseIds.isNotEmpty,
        onSaveNew: (name, gender, birthDate, calendar, leap, alsoSpouse, _) async {
          final newM = await api.post('/family/members', {
            'name': name,
            'gender': gender,
            if (birthDate != null) 'birth_date': birthDate,
            'birth_calendar': calendar,
            'lunar_leap': leap,
          });
          final newId = newM['id'] as String;
          await api.post('/family/relations', {
            'kind': 'parent',
            'from_id': _id,
            'to_id': newId,
          });
          if (alsoSpouse && mySpouseIds.isNotEmpty) {
            await api.post('/family/relations', {
              'kind': 'parent',
              'from_id': mySpouseIds.first,
              'to_id': newId,
            });
          }
        },
        onSaveExisting: (existingId, alsoSpouse, _) async {
          await api.post('/family/relations', {
            'kind': 'parent',
            'from_id': _id,
            'to_id': existingId,
          });
          if (alsoSpouse && mySpouseIds.isNotEmpty) {
            await api.post('/family/relations', {
              'kind': 'parent',
              'from_id': mySpouseIds.first,
              'to_id': existingId,
            });
          }
        },
      ),
    );
    if (result == true && context.mounted) {
      Navigator.pop(context, true);
    }
  }

  // ── 형제 추가 ──────────────────────────────
  Future<void> _openSiblingAdd(BuildContext context) async {
    final parentIds = <String>[
      for (final r in widget.parentRels)
        if (r['child_id'] == _id && r['parent_id'] != null)
          r['parent_id'] as String,
    ];
    if (parentIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.familyTreeNeedParentFirst)),
      );
      return;
    }
    final api = ref.read(apiClientProvider);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _RelationAddSheet(
        title: context.l10n.familyTreeAddSiblingTitle(_name),
        allMembers: widget.allMembers,
        excludeId: _id,
        showSpouseParentCheckbox: false,
        onSaveNew: (name, gender, birthDate, calendar, leap, _, _) async {
          final newM = await api.post('/family/members', {
            'name': name,
            'gender': gender,
            if (birthDate != null) 'birth_date': birthDate,
            'birth_calendar': calendar,
            'lunar_leap': leap,
          });
          final newId = newM['id'] as String;
          for (final pid in parentIds) {
            await api.post('/family/relations',
                {'kind': 'parent', 'from_id': pid, 'to_id': newId});
          }
        },
        onSaveExisting: (existingId, _, _) async {
          for (final pid in parentIds) {
            await api.post('/family/relations',
                {'kind': 'parent', 'from_id': pid, 'to_id': existingId});
          }
        },
      ),
    );
    if (result == true && context.mounted) {
      Navigator.pop(context, true);
    }
  }

  // ── 부모 추가 ──────────────────────────────
  Future<void> _openParentAdd(BuildContext context) async {
    final api = ref.read(apiClientProvider);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _RelationAddSheet(
        title: context.l10n.familyTreeAddParentTitle(_name),
        allMembers: widget.allMembers,
        excludeId: _id,
        showSpouseParentCheckbox: false,
        onSaveNew: (name, gender, birthDate, calendar, leap, p1, p2) async {
          final newM = await api.post('/family/members', {
            'name': name,
            'gender': gender,
            if (birthDate != null) 'birth_date': birthDate,
            'birth_calendar': calendar,
            'lunar_leap': leap,
          });
          await api.post('/family/relations', {
            'kind': 'parent',
            'from_id': newM['id'],
            'to_id': _id,
          });
        },
        onSaveExisting: (existingId, p1, p2) async {
          await api.post('/family/relations', {
            'kind': 'parent',
            'from_id': existingId,
            'to_id': _id,
          });
        },
      ),
    );
    if (result == true && context.mounted) {
      Navigator.pop(context, true);
    }
  }

  // ── 정보 수정 ──────────────────────────────
  Future<void> _openEdit(BuildContext context) async {
    final api = ref.read(apiClientProvider);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditMemberSheet(
        member: widget.member,
        onSave: (name, gender, birthDate, calendar, leap) async {
          await api.patch('/family/members/$_id', {
            'name': name,
            'gender': gender,
            'birth_date': birthDate,
            'birth_calendar': calendar,
            'lunar_leap': leap,
            'death_date': widget.member['death_date'],
            'note': widget.member['note'],
          });
        },
      ),
    );
    if (result == true && context.mounted) {
      Navigator.pop(context, true);
    }
  }

  // ── 삭제 ──────────────────────────────────
  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.familyTreeDeleteTitle),
        content: Text(context.l10n.familyTreeDeleteConfirm(_name)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.l10n.commonCancel)),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.l10n.familyTreeDelete,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _run(() async {
        await ref.read(apiClientProvider).delete('/family/members/$_id');
      });
    }
  }
}

// ──────────────────────────────────────────────
// 관계 추가 시트 (배우자 / 자녀 / 부모 공통)
// ──────────────────────────────────────────────
class _RelationAddSheet extends StatefulWidget {
  const _RelationAddSheet({
    required this.title,
    required this.allMembers,
    required this.excludeId,
    required this.showSpouseParentCheckbox,
    required this.onSaveNew,
    required this.onSaveExisting,
  });

  final String title;
  final List<Map<String, dynamic>> allMembers;
  final String excludeId;
  final bool showSpouseParentCheckbox;

  final Future<void> Function(
      String name, String? gender, String? birthDate, String calendar, bool leap,
      bool alsoSpouse, String? existingId) onSaveNew;
  final Future<void> Function(
      String existingId, bool alsoSpouse, String? existingId2) onSaveExisting;

  @override
  State<_RelationAddSheet> createState() => _RelationAddSheetState();
}

class _RelationAddSheetState extends State<_RelationAddSheet> {
  bool _useExisting = false;
  String? _selectedExistingId;
  final _nameCtrl = TextEditingController();
  final _birthDateCtrl = TextEditingController();
  String? _gender;
  String _calendar = 'solar';
  bool _lunarLeap = false;
  bool _alsoSpouse = false;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _birthDateCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _candidates =>
      widget.allMembers.where((m) => m['id'] != widget.excludeId).toList();

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      if (_useExisting) {
        if (_selectedExistingId == null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(context.l10n.familyTreeSelectPersonError)));
          setState(() => _saving = false);
          return;
        }
        await widget.onSaveExisting(_selectedExistingId!, _alsoSpouse, null);
      } else {
        final name = _nameCtrl.text.trim();
        if (name.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.familyTreeNameRequired)));
          setState(() => _saving = false);
          return;
        }
        final bd = _birthDateCtrl.text.trim();
        await widget.onSaveNew(
            name, _gender, bd.isEmpty ? null : bd, _calendar, _lunarLeap, _alsoSpouse, null);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.familyTreeSaveFailed(e.toString()))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          if (_candidates.isNotEmpty)
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(context.l10n.familyTreeNewPerson)),
                ButtonSegment(value: true, label: Text(context.l10n.familyTreeExistingPerson)),
              ],
              selected: {_useExisting},
              onSelectionChanged: (s) =>
                  setState(() => _useExisting = s.first),
            ),
          const SizedBox(height: 16),
          if (_useExisting) ...[
            DropdownButtonFormField<String>(
              initialValue: _selectedExistingId,
              decoration: InputDecoration(
                labelText: context.l10n.familyTreeSelectPerson,
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final m in _candidates)
                  DropdownMenuItem(
                    value: m['id'] as String,
                    child: Text(m['name'] as String),
                  ),
              ],
              onChanged: (v) => setState(() => _selectedExistingId = v),
            ),
          ] else ...[
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(
                labelText: context.l10n.familyTreeName,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(context.l10n.familyTreeGenderLabel),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(context.l10n.familyTreeMale),
                  selected: _gender == 'M',
                  selectedColor: _colorMale.withAlpha(180),
                  labelStyle: TextStyle(
                    color: _gender == 'M' ? Colors.white : null,
                  ),
                  onSelected: (v) => setState(() => _gender = v ? 'M' : null),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(context.l10n.familyTreeFemale),
                  selected: _gender == 'F',
                  selectedColor: _colorFemale.withAlpha(180),
                  labelStyle: TextStyle(
                    color: _gender == 'F' ? Colors.white : null,
                  ),
                  onSelected: (v) => setState(() => _gender = v ? 'F' : null),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _birthDateCtrl,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: context.l10n.familyTreeBirthdayLabel,
                hintText: context.l10n.familyTreeBirthdayHint,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'solar', label: Text(context.l10n.familyTreeSolar)),
                ButtonSegment(value: 'lunar', label: Text(context.l10n.familyTreeLunar)),
              ],
              selected: {_calendar},
              onSelectionChanged: (s) => setState(() => _calendar = s.first),
            ),
            if (_calendar == 'lunar') ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.familyTreeLeapMonth),
                value: _lunarLeap,
                onChanged: (v) => setState(() => _lunarLeap = v ?? false),
              ),
            ],
          ],
          if (widget.showSpouseParentCheckbox) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.familyTreeAlsoSpouseParent),
              value: _alsoSpouse,
              onChanged: (v) => setState(() => _alsoSpouse = v ?? false),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.l10n.commonSave),
            ),
          ),
        ],
      ),
    );
  }
}

// ──────────────────────────────────────────────
// 정보 수정 시트
// ──────────────────────────────────────────────
class _EditMemberSheet extends StatefulWidget {
  const _EditMemberSheet({required this.member, required this.onSave});
  final Map<String, dynamic> member;
  final Future<void> Function(
      String name,
      String? gender,
      String? birthDate,
      String calendar,
      bool leap) onSave;

  @override
  State<_EditMemberSheet> createState() => _EditMemberSheetState();
}

class _EditMemberSheetState extends State<_EditMemberSheet> {
  late final TextEditingController _name;
  late final TextEditingController _date;
  late String? _gender;
  late String _calendar;
  late bool _leap;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name =
        TextEditingController(text: widget.member['name'] as String? ?? '');
    _date =
        TextEditingController(text: widget.member['birth_date'] as String? ?? '');
    _gender = widget.member['gender'] as String?;
    _calendar = (widget.member['birth_calendar'] as String?) ?? 'solar';
    _leap = widget.member['lunar_leap'] == true;
  }

  @override
  void dispose() {
    _name.dispose();
    _date.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.familyTreeNameRequired)));
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.onSave(
        name,
        _gender,
        _date.text.trim().isEmpty ? null : _date.text.trim(),
        _calendar,
        _leap,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.familyTreeSaveFailed(e.toString()))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.familyTreeEditInfoTitle,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: context.l10n.familyTreeName,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(context.l10n.familyTreeGenderLabel),
              const SizedBox(width: 8),
              ChoiceChip(
                label: Text(context.l10n.familyTreeMale),
                selected: _gender == 'M',
                selectedColor: _colorMale.withAlpha(180),
                labelStyle:
                    TextStyle(color: _gender == 'M' ? Colors.white : null),
                onSelected: (v) => setState(() => _gender = v ? 'M' : null),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: Text(context.l10n.familyTreeFemale),
                selected: _gender == 'F',
                selectedColor: _colorFemale.withAlpha(180),
                labelStyle:
                    TextStyle(color: _gender == 'F' ? Colors.white : null),
                onSelected: (v) => setState(() => _gender = v ? 'F' : null),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _date,
            keyboardType: TextInputType.datetime,
            decoration: InputDecoration(
              labelText: context.l10n.familyTreeBirthdayLabel,
              hintText: context.l10n.familyTreeBirthdayHint,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'solar', label: Text(context.l10n.familyTreeSolar)),
              ButtonSegment(value: 'lunar', label: Text(context.l10n.familyTreeLunar)),
            ],
            selected: {_calendar},
            onSelectionChanged: (s) => setState(() => _calendar = s.first),
          ),
          if (_calendar == 'lunar') ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.familyTreeLeapMonth),
              value: _leap,
              onChanged: (v) => setState(() => _leap = v ?? false),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.l10n.commonSave),
            ),
          ),
        ],
      ),
    );
  }
}

// ──────────────────────────────────────────────
// 새 인물 추가 시트 (FAB용 독립 인물)
// ──────────────────────────────────────────────
class _AddMemberSheet extends StatefulWidget {
  const _AddMemberSheet({required this.title, required this.onSave});
  final String title;
  final Future<void> Function(
      String name, String? gender, String? birthDate, String calendar, bool leap) onSave;

  @override
  State<_AddMemberSheet> createState() => _AddMemberSheetState();
}

class _AddMemberSheetState extends State<_AddMemberSheet> {
  final _name = TextEditingController();
  final _birthDate = TextEditingController();
  String? _gender;
  String _calendar = 'solar';
  bool _lunarLeap = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _birthDate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.familyTreeNameRequired)));
      return;
    }
    setState(() => _saving = true);
    try {
      final bd = _birthDate.text.trim();
      await widget.onSave(name, _gender, bd.isEmpty ? null : bd, _calendar, _lunarLeap);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.familyTreeSaveFailed(e.toString()))));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(
              labelText: context.l10n.familyTreeName,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(context.l10n.familyTreeGenderLabel),
              const SizedBox(width: 8),
              ChoiceChip(
                label: Text(context.l10n.familyTreeMale),
                selected: _gender == 'M',
                selectedColor: _colorMale.withAlpha(180),
                labelStyle:
                    TextStyle(color: _gender == 'M' ? Colors.white : null),
                onSelected: (v) => setState(() => _gender = v ? 'M' : null),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: Text(context.l10n.familyTreeFemale),
                selected: _gender == 'F',
                selectedColor: _colorFemale.withAlpha(180),
                labelStyle:
                    TextStyle(color: _gender == 'F' ? Colors.white : null),
                onSelected: (v) => setState(() => _gender = v ? 'F' : null),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _birthDate,
            keyboardType: TextInputType.datetime,
            decoration: InputDecoration(
              labelText: context.l10n.familyTreeBirthdayLabel,
              hintText: context.l10n.familyTreeBirthdayHint,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'solar', label: Text(context.l10n.familyTreeSolar)),
              ButtonSegment(value: 'lunar', label: Text(context.l10n.familyTreeLunar)),
            ],
            selected: {_calendar},
            onSelectionChanged: (s) => setState(() => _calendar = s.first),
          ),
          if (_calendar == 'lunar') ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.familyTreeLeapMonth),
              value: _lunarLeap,
              onChanged: (v) => setState(() => _lunarLeap = v ?? false),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(context.l10n.familyTreeAdd),
            ),
          ),
        ],
      ),
    );
  }
}
