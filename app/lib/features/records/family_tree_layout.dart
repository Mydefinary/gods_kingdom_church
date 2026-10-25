// family_tree_layout.dart
//
// 부부 중심(couple-centered) 가계도 레이아웃 — 순수 계산 (Flutter UI 의존 없음).
//
// 참조: docs/가계도.drawio
//   * 최하단(가장 아래 행) = 중심 부부: is_self 인물 + 그의 첫 배우자.
//     본인은 좌측, 배우자는 우측에 충분히 띄워 배치.
//   * 화면을 좌/우로 나눠 본인 가족은 왼쪽, 배우자 가족은 오른쪽 영역에 배치.
//   * 각 측에서 위로 쌓는다:
//       - 1티어 위: 그 사람의 형제자매(+각 형제의 배우자).
//       - 2티어 위: 그 사람의 부모(부부).
//       - 3티어+: 조부모 등 조상(데이터 있으면 계속 위로).
//   * 중심 부부의 자식이 있으면 최하단보다 한 단 아래(중앙)에 분기 배치.
//   * 누락 방지: 위 규칙으로 배치되지 못한 인물(고립 멤버 등)은
//     별도 영역(오른쪽 끝)에 격자로 모아 배치한다.
//
// 좌표계: tier(세로 단계)는 "위로 갈수록 작은 행 인덱스". 최종 y는
//   (maxTier - tier) * rowStep 로 변환해 최하단이 화면 맨 아래가 되게 한다.
//   (참조 그림처럼 중심 부부가 시각적 최하단.)

/// 가계도 레이아웃 모드.
///  * couple  = 부부 중심(현재 기본). 중심 부부 최하단, 형제 1티어·부모 2티어.
///  * lineage = 족보형(나 중심 세대 트리). self=중앙 세대, 부모 위·자식 아래·형제 옆.
enum FamilyTreeLayoutMode { couple, lineage }

// ════════════════════════════════════════════════════════════════════
// 출생 순서 정렬 — 형제/자식을 생년월일 오름차순(연장자=먼저=왼쪽)으로 배치.
//
//  * birth_date(YYYY-MM-DD, 부분 날짜 YYYY 또는 YYYY-MM도 허용)를 비교 가능한
//    정렬키(연·월·일)로 파싱한다. 파싱 가능한 값끼리 날짜 비교.
//  * birth_date가 없거나 파싱 불가한 멤버는 "맨 뒤"로 보내고, 그들 사이/동일
//    날짜는 입력(등록) 순서로 안정 정렬한다.
//  * (확장 대비) 멤버에 향후 birth_order 속성이 생기면 birth_date보다 우선하도록
//    [_BirthOrdering.compare]를 분리해 두었다 — 현재는 birth_date 기준만 사용.
// ════════════════════════════════════════════════════════════════════

/// 한 인물의 출생 순서 정렬 키. (생년월일 파싱 결과 + 등록 순서 tiebreak)
class _BirthKey {
  const _BirthKey(this.year, this.month, this.day, this.order, this.hasDate);

  /// 파싱된 연/월/일. 부분 날짜는 누락분을 0으로 채워 "같은 해 안에서 앞"으로 둔다.
  final int year;
  final int month;
  final int day;

  /// 입력(등록) 순서 — 동일 날짜/무날짜 안정 정렬용.
  final int order;

  /// 파싱 가능한 생년월일이 있었는지. 없으면 맨 뒤로 보낸다.
  final bool hasDate;
}

/// 출생 순서 비교기. id 목록을 받아 멤버 정렬키를 만들고 비교한다.
class _BirthOrdering {
  _BirthOrdering(List<String> memberIds, Map<String, String?> birthDates) {
    for (var i = 0; i < memberIds.length; i++) {
      final id = memberIds[i];
      _keys[id] = _parse(birthDates[id], i);
    }
  }

  final Map<String, _BirthKey> _keys = {};

  /// "YYYY-MM-DD" / "YYYY-MM" / "YYYY" (구분자 -·/·. 허용)를 정렬키로 파싱.
  static _BirthKey _parse(String? raw, int order) {
    if (raw == null) return _BirthKey(0, 0, 0, order, false);
    final s = raw.trim();
    if (s.isEmpty) return _BirthKey(0, 0, 0, order, false);
    final parts = s.split(RegExp(r'[-/.]')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return _BirthKey(0, 0, 0, order, false);
    final y = int.tryParse(parts[0]);
    if (y == null) return _BirthKey(0, 0, 0, order, false);
    final m = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final d = parts.length > 2 ? (int.tryParse(parts[2]) ?? 0) : 0;
    return _BirthKey(y, m, d, order, true);
  }

  /// 출생 순서 비교: 생년월일 오름차순(연장자 먼저). 무날짜는 맨 뒤(등록 순서).
  int compare(String a, String b) {
    final ka = _keys[a] ?? const _BirthKey(0, 0, 0, 1 << 30, false);
    final kb = _keys[b] ?? const _BirthKey(0, 0, 0, 1 << 30, false);
    // 날짜 있는 멤버 우선 (없는 멤버는 맨 뒤).
    if (ka.hasDate != kb.hasDate) return ka.hasDate ? -1 : 1;
    if (ka.hasDate && kb.hasDate) {
      if (ka.year != kb.year) return ka.year.compareTo(kb.year);
      if (ka.month != kb.month) return ka.month.compareTo(kb.month);
      if (ka.day != kb.day) return ka.day.compareTo(kb.day);
    }
    // 동일 날짜 또는 둘 다 무날짜 → 등록 순서로 안정 정렬.
    return ka.order.compareTo(kb.order);
  }

  /// 리스트를 출생 순서로 정렬(안정). 원본은 보존, 새 리스트 반환.
  List<String> sorted(Iterable<String> ids) {
    final list = ids.toList();
    list.sort(compare);
    return list;
  }
}

/// 한 인물 노드의 배치 결과.
class TreeNode {
  TreeNode(this.id);

  final String id;

  /// 세로 티어/세대. couple: 중심 부부=0, 형제=1, 부모=2(클수록 위), 자식=-1.
  /// lineage: self=0, 부모=-1, 자식=+1(작을수록 위). 두 모드 모두 최종 y만 렌더에 사용.
  int tier = 0;

  /// 배치 좌표 (픽셀). 카드의 좌상단 기준.
  double x = 0;
  double y = 0;
}

/// 부부(또는 단독) 한 쌍을 묶은 단위.
class CoupleUnit {
  CoupleUnit(this.members);

  /// 1명(단독) 또는 2명(부부).
  final List<String> members;

  String get key => members.join('+');
}

/// 부모→자식 연결선 (개인노드 기준).
class ParentChildLink {
  const ParentChildLink({required this.parentId, required this.childId});
  final String parentId;
  final String childId;
}

/// 부부 연결선.
class SpouseLink {
  const SpouseLink({required this.aId, required this.bId});
  final String aId;
  final String bId;
}

/// 레이아웃 결과 전체.
class FamilyLayout {
  FamilyLayout({
    required this.nodes,
    required this.couples,
    required this.parentLinks,
    required this.spouseLinks,
    required this.width,
    required this.height,
    required this.cardW,
    required this.cardH,
  });

  /// id → 배치된 노드.
  final Map<String, TreeNode> nodes;

  /// 부부/단독 단위 목록.
  final List<CoupleUnit> couples;

  /// 부모-자식 연결선 (유효한 멤버만).
  final List<ParentChildLink> parentLinks;

  /// 부부 연결선 (유효한 멤버만).
  final List<SpouseLink> spouseLinks;

  /// 전체 캔버스 크기.
  final double width;
  final double height;

  final double cardW;
  final double cardH;
}

/// 부부 중심 레이아웃 계산기.
///
/// [memberIds]: 멤버 id 목록 (입력 순서가 결정적 정렬에 사용됨).
/// [parentRels]: [{parent_id, child_id}]
/// [spouseRels]: [{a_id, b_id}]
/// [selfId]: is_self 인물 id (없으면 첫 멤버를 중심으로 사용).
class FamilyTreeLayout {
  FamilyTreeLayout({
    required this.memberIds,
    required this.parentRels,
    required this.spouseRels,
    this.selfId,
    Map<String, String?>? birthDates,
    this.cardW = 124,
    this.cardH = 124,
    this.hGap = 32, // 같은 티어 인접 카드/단위 사이 가로 여백
    this.coupleGap = 44, // 부부 두 카드 사이 여백 (중심 부부는 더 넓게)
    this.sideGap = 150, // 본인 영역과 배우자 영역 사이 여백
    this.vGap = 80, // 티어 간 세로 여백
  }) : _ordering = _BirthOrdering(memberIds, birthDates ?? const {});

  final List<String> memberIds;
  final List<Map<String, dynamic>> parentRels;
  final List<Map<String, dynamic>> spouseRels;
  final String? selfId;

  /// 형제/자식 출생 순서(생년월일 오름차순) 정렬기.
  final _BirthOrdering _ordering;

  final double cardW;
  final double cardH;
  final double hGap;
  final double coupleGap;
  final double sideGap;
  final double vGap;

  late final Set<String> _ids = memberIds.toSet();

  // 관계 인덱스 (유효 멤버만).
  final Map<String, List<String>> _spousesOf = {};
  final Map<String, List<String>> _parentsOf = {};
  final Map<String, List<String>> _childrenOf = {};
  final List<SpouseLink> _spouseLinks = [];
  final List<ParentChildLink> _parentLinks = [];

  void _buildIndex() {
    for (final s in spouseRels) {
      final a = s['a_id'] as String?;
      final b = s['b_id'] as String?;
      if (a == null || b == null) continue;
      if (!_ids.contains(a) || !_ids.contains(b)) continue;
      _spousesOf.putIfAbsent(a, () => []);
      _spousesOf.putIfAbsent(b, () => []);
      if (!_spousesOf[a]!.contains(b)) _spousesOf[a]!.add(b);
      if (!_spousesOf[b]!.contains(a)) _spousesOf[b]!.add(a);
      _spouseLinks.add(SpouseLink(aId: a, bId: b));
    }
    for (final r in parentRels) {
      final p = r['parent_id'] as String?;
      final c = r['child_id'] as String?;
      if (p == null || c == null) continue;
      if (!_ids.contains(p) || !_ids.contains(c)) continue;
      _parentsOf.putIfAbsent(c, () => []);
      _childrenOf.putIfAbsent(p, () => []);
      if (!_parentsOf[c]!.contains(p)) _parentsOf[c]!.add(p);
      if (!_childrenOf[p]!.contains(c)) _childrenOf[p]!.add(c);
      _parentLinks.add(ParentChildLink(parentId: p, childId: c));
    }
  }

  String? _firstSpouseOf(String id) {
    final sp = _spousesOf[id];
    if (sp == null || sp.isEmpty) return null;
    return sp.first;
  }

  /// id의 부모 목록 (입력 순서 결정적).
  List<String> _parentsList(String id) => _parentsOf[id] ?? const [];

  /// id의 형제자매 = 같은 부모를 공유하는 다른 인물 (id, 배우자 제외).
  /// 결정적 순서로 반환.
  List<String> _siblingsOf(String id, Set<String> excluded) {
    final result = <String>[];
    final seen = <String>{};
    for (final p in _parentsList(id)) {
      for (final c in _childrenOf[p] ?? const []) {
        if (c == id) continue;
        if (excluded.contains(c)) continue;
        if (seen.add(c)) result.add(c);
      }
    }
    // 형제는 출생 순서(생년월일 오름차순, 연장자 먼저)로 정렬. 무날짜는 맨 뒤.
    result.sort(_ordering.compare);
    return result;
  }

  // ────────────────────────────────────────────────
  // 배치 상태
  // ────────────────────────────────────────────────
  final Map<String, TreeNode> _nodes = {};
  final List<CoupleUnit> _couples = [];
  final Set<String> _placed = {};

  TreeNode _node(String id) => _nodes.putIfAbsent(id, () => TreeNode(id));

  /// 한 단위(부부/단독)를 주어진 중심 x, 티어에 배치한다.
  /// 반환: 배치된 단위의 [left, right] 가로 범위.
  void _placeUnitAt(List<String> members, double leftX, int tier) {
    var x = leftX;
    for (final m in members) {
      if (_placed.contains(m)) continue;
      _node(m)
        ..tier = tier
        ..x = x;
      _placed.add(m);
      x += cardW + coupleGap;
    }
  }

  /// 한 사람(person)을 중심으로, 그 위쪽(형제 1티어, 부모 2티어, 조상 3티어…)을
  /// [regionLeft]에서 시작하는 영역에 재귀 배치한다.
  ///
  /// 반환: 이 사람과 그 조상 서브트리가 차지한 가로 범위의 우측 끝(다음 시작점).
  /// [anchorOut]: 이 사람 카드의 중심 x (호출자가 부부선/자식 분기에 사용).
  ///
  /// [mirror]: 좌우 미러링.
  ///   * false(본인 측, 기본): 왼→오 = [형제그룹들] [본인]. 형제가 본인 왼쪽 바깥.
  ///   * true (배우자 측):     왼→오 = [배우자] [형제그룹들]. 형제가 배우자 오른쪽 바깥.
  ///   이로써 중심 부부 기준 좌우 순서가
  ///   [나의 형제들 … 나 — 배우자 … 배우자의 형제들] 가 된다.
  double _placeAncestry({
    required String person,
    required double regionLeft,
    required int personTier,
    required List<double> anchorOut, // [centerX] 반환 채널
    bool mirror = false,
  }) {
    // 1티어 위(personTier+1): 형제자매(+각 형제의 배우자).
    // 2티어 위(personTier+2): 부모 부부 (+ 각 부모의 조상은 재귀).
    //
    // 가로 배치 전략(왼→오):
    //   본인 측:   [형제그룹들] [본인] — 본인은 형제 줄 우측 끝, 형제는 왼쪽 바깥.
    //   배우자 측: [배우자] [형제그룹들] — 배우자가 좌측, 형제는 오른쪽 바깥(미러).
    //   본인은 personTier(아래), 형제는 personTier+1(한 줄 위)에 둔다.
    //   부모 부부는 형제+본인 묶음의 중앙 위(personTier+2)에 둔다.
    //   부모의 조상은 부모 위로 재귀.

    final cursor = <double>[regionLeft]; // 가변 커서

    // 형제(+형제 배우자) 단위들을 구성 (내부는 생년월일 오름차순 = _siblingsOf 정렬).
    final siblings = _siblingsOf(person, {person});
    final siblingUnits = <List<String>>[];
    final usedAsSiblingSpouse = <String>{};
    for (final sib in siblings) {
      if (_placed.contains(sib)) continue;
      if (usedAsSiblingSpouse.contains(sib)) continue;
      final sp = _firstSpouseOf(sib);
      if (sp != null && !_placed.contains(sp) && sp != person) {
        siblingUnits.add([sib, sp]);
        usedAsSiblingSpouse.add(sp);
      } else {
        siblingUnits.add([sib]);
      }
    }

    final siblingCenters = <double>[];
    late final double personCenter;

    void placeSiblings() {
      for (final u in siblingUnits) {
        final unitLeft = cursor[0];
        _placeUnitAt(u, unitLeft, personTier + 1);
        final w = u.length * cardW + (u.length - 1) * coupleGap;
        siblingCenters.add(unitLeft + w / 2);
        cursor[0] = unitLeft + w + hGap;
      }
    }

    void placePerson() {
      final personLeft = cursor[0];
      _node(person)
        ..tier = personTier
        ..x = personLeft;
      _placed.add(person);
      personCenter = personLeft + cardW / 2;
      cursor[0] = personLeft + cardW + hGap;
    }

    if (mirror) {
      // 배우자 측: 본인(배우자) 먼저, 그 오른쪽에 형제 그룹들.
      placePerson();
      placeSiblings();
    } else {
      // 본인 측: 형제 그룹들 먼저, 그 오른쪽 끝에 본인.
      placeSiblings();
      placePerson();
    }

    anchorOut
      ..clear()
      ..add(personCenter);

    // 부모 부부 (2티어 위 = personTier+2). 부모는 형제+본인 묶음의 중앙 위.
    final parents = _parentsList(person).where((p) => !_placed.contains(p)).toList();
    if (parents.isNotEmpty) {
      // 형제 + 본인 묶음의 중앙.
      final groupCenters = <double>[...siblingCenters, personCenter];
      final groupCenter =
          groupCenters.reduce((a, b) => a + b) / groupCenters.length;

      // 부모 부부 폭.
      final pw = parents.length * cardW + (parents.length - 1) * coupleGap;
      var parentLeft = groupCenter - pw / 2;
      if (parentLeft < regionLeft) parentLeft = regionLeft;
      _placeUnitAt(parents, parentLeft, personTier + 2);

      // 부모의 조상(조부모…)을 부모 위로 재귀 배치.
      // 부모 중 "혈통 부모"(person의 부모) 각각에 대해 그 위 조상을 올린다.
      // 첫 부모(혈통)에 대해서만 조상 재귀(중복 방지·결정적).
      var ancestorCursor = parentLeft;
      for (final p in parents) {
        final grand = _parentsList(p).where((g) => !_placed.contains(g)).toList();
        if (grand.isEmpty) continue;
        final pCenter = _node(p).x + cardW / 2;
        final gw = grand.length * cardW + (grand.length - 1) * coupleGap;
        var gLeft = pCenter - gw / 2;
        if (gLeft < ancestorCursor) gLeft = ancestorCursor;
        _placeUnitAt(grand, gLeft, personTier + 3);
        ancestorCursor = gLeft + gw + hGap;
      }

      final parentRight = parentLeft + pw;
      if (parentRight + hGap > cursor[0]) cursor[0] = parentRight + hGap;
    }

    return cursor[0];
  }

  /// 레이아웃 계산 실행.
  FamilyLayout layout() {
    _buildIndex();
    _nodes.clear();
    _couples.clear();
    _placed.clear();

    if (memberIds.isEmpty) {
      return FamilyLayout(
        nodes: const {},
        couples: const [],
        parentLinks: const [],
        spouseLinks: const [],
        width: 0,
        height: 0,
        cardW: cardW,
        cardH: cardH,
      );
    }

    // 중심 인물 = self (없으면 첫 멤버).
    String center = selfId ?? memberIds.first;
    if (!_ids.contains(center)) center = memberIds.first;

    // 중심 배우자 = 첫 배우자 (없으면 단독 fallback).
    final spouse = _firstSpouseOf(center);

    const centerTier = 0;

    // ── 본인 영역(왼쪽): 본인의 조상 서브트리 배치 ───────────
    final selfAnchor = <double>[];
    final selfRight = _placeAncestry(
      person: center,
      regionLeft: 0,
      personTier: centerTier,
      anchorOut: selfAnchor,
    );
    final selfCenterX = selfAnchor.isNotEmpty ? selfAnchor.first : cardW / 2;

    double spouseCenterX = selfCenterX;

    // ── 배우자 영역(오른쪽): 배우자의 조상 서브트리 배치 ──────
    if (spouse != null && !_placed.contains(spouse)) {
      final spouseAnchor = <double>[];
      final regionLeft = selfRight + sideGap;
      _placeAncestry(
        person: spouse,
        regionLeft: regionLeft,
        personTier: centerTier,
        anchorOut: spouseAnchor,
        mirror: true, // 배우자의 형제는 배우자 오른쪽 바깥에.
      );
      spouseCenterX =
          spouseAnchor.isNotEmpty ? spouseAnchor.first : regionLeft + cardW / 2;
    }

    // ── 중심 부부의 자식(들): 한 단 아래(tier -1), 중심 부부 중앙 밑 ──
    final childIds = <String>[];
    final seenChild = <String>{};
    for (final c in _childrenOf[center] ?? const []) {
      if (_placed.contains(c)) continue;
      if (seenChild.add(c)) childIds.add(c);
    }
    if (spouse != null) {
      for (final c in _childrenOf[spouse] ?? const []) {
        if (_placed.contains(c)) continue;
        if (seenChild.add(c)) childIds.add(c);
      }
    }
    // 자식은 출생 순서(생년월일 오름차순, 연장자 먼저)로 정렬. 무날짜는 맨 뒤.
    childIds.sort(_ordering.compare);

    if (childIds.isNotEmpty) {
      // 자식 단위(자식+그 배우자)들을 중심 부부 중앙 밑에 가로 나열.
      final coupleMid = (selfCenterX + spouseCenterX) / 2;
      final childUnits = <List<String>>[];
      final usedChildSpouse = <String>{};
      for (final ch in childIds) {
        if (_placed.contains(ch) || usedChildSpouse.contains(ch)) continue;
        final sp = _firstSpouseOf(ch);
        if (sp != null && !_placed.contains(sp) && sp != center && sp != spouse) {
          childUnits.add([ch, sp]);
          usedChildSpouse.add(sp);
        } else {
          childUnits.add([ch]);
        }
      }
      // 전체 폭.
      double totalW = 0;
      for (final u in childUnits) {
        totalW += u.length * cardW + (u.length - 1) * coupleGap + hGap;
      }
      totalW -= hGap;
      var x = coupleMid - totalW / 2;
      if (x < 0) x = 0;
      for (final u in childUnits) {
        _placeUnitAt(u, x, centerTier - 1);
        x += u.length * cardW + (u.length - 1) * coupleGap + hGap;
      }
    }

    // ── 남은(미배치) 멤버: 고립 영역에 격자 배치 (누락 방지) ──────
    final leftovers = [for (final id in memberIds) if (!_placed.contains(id)) id];
    if (leftovers.isNotEmpty) {
      // 현재 배치된 가장 오른쪽 + 간격에서 시작.
      double maxRight = 0;
      for (final n in _nodes.values) {
        if (n.x + cardW > maxRight) maxRight = n.x + cardW;
      }
      final baseX = maxRight + sideGap;
      const perRow = 4;
      for (var i = 0; i < leftovers.length; i++) {
        final col = i % perRow;
        final row = i ~/ perRow;
        _node(leftovers[i])
          ..tier = centerTier + row // 위쪽 영역에 모음
          ..x = baseX + col * (cardW + hGap);
        _placed.add(leftovers[i]);
      }
    }

    // ── 부부 단위 목록 구성 (위젯/테스트용) ──────────────────
    final assigned = <String>{};
    for (final id in memberIds) {
      if (assigned.contains(id)) continue;
      final sp = _firstSpouseOf(id);
      if (sp != null && !assigned.contains(sp)) {
        _couples.add(CoupleUnit([id, sp]));
        assigned.add(id);
        assigned.add(sp);
      } else {
        _couples.add(CoupleUnit([id]));
        assigned.add(id);
      }
    }

    // ── 티어 → y 변환 (티어 클수록 위; 최하단이 화면 맨 아래) ────
    int maxTier = 0;
    int minTier = 0;
    for (final n in _nodes.values) {
      if (n.tier > maxTier) maxTier = n.tier;
      if (n.tier < minTier) minTier = n.tier;
    }
    final rowStep = cardH + vGap;
    const margin = 32.0;

    double minX = double.infinity;
    for (final n in _nodes.values) {
      // y: maxTier가 맨 위(row 0), minTier(자식)가 맨 아래.
      final rowIndex = maxTier - n.tier;
      n.y = margin + rowIndex * rowStep;
      if (n.x < minX) minX = n.x;
    }
    if (minX == double.infinity) minX = 0;
    final shiftX = margin - minX;

    double maxRight = 0;
    double maxBottom = 0;
    for (final n in _nodes.values) {
      n.x += shiftX;
      if (n.x + cardW > maxRight) maxRight = n.x + cardW;
      if (n.y + cardH > maxBottom) maxBottom = n.y + cardH;
    }

    return FamilyLayout(
      nodes: Map<String, TreeNode>.from(_nodes),
      couples: List<CoupleUnit>.from(_couples),
      parentLinks: List<ParentChildLink>.from(_parentLinks),
      spouseLinks: List<SpouseLink>.from(_spouseLinks),
      width: maxRight + margin,
      height: maxBottom + margin,
      cardW: cardW,
      cardH: cardH,
    );
  }
}

// ════════════════════════════════════════════════════════════════════
// 공통 진입점 — 모드에 따라 부부형/족보형 계산기를 선택.
// 동일한 FamilyLayout(노드·부부선·부모자식선) 구조를 반환해 같은 렌더러가 그린다.
// ════════════════════════════════════════════════════════════════════

/// 부부 중심 레이아웃 계산.
FamilyLayout computeCoupleLayout({
  required List<String> memberIds,
  required List<Map<String, dynamic>> parentRels,
  required List<Map<String, dynamic>> spouseRels,
  String? selfId,
  Map<String, String?>? birthDates,
  double cardW = 124,
  double cardH = 124,
}) =>
    FamilyTreeLayout(
      memberIds: memberIds,
      parentRels: parentRels,
      spouseRels: spouseRels,
      selfId: selfId,
      birthDates: birthDates,
      cardW: cardW,
      cardH: cardH,
    ).layout();

/// 족보형(나 중심 세대 트리) 레이아웃 계산.
FamilyLayout computeLineageLayout({
  required List<String> memberIds,
  required List<Map<String, dynamic>> parentRels,
  required List<Map<String, dynamic>> spouseRels,
  String? selfId,
  Map<String, String?>? birthDates,
  double cardW = 124,
  double cardH = 124,
}) =>
    LineageTreeLayout(
      memberIds: memberIds,
      parentRels: parentRels,
      spouseRels: spouseRels,
      selfId: selfId,
      birthDates: birthDates,
      cardW: cardW,
      cardH: cardH,
    ).layout();

// ════════════════════════════════════════════════════════════════════
// 족보형(lineage) 레이아웃 — 개인노드 기반 세대 트리.
//
// 설계 원칙(커밋 46ace69 포팅, 현재 모델/카드 시그니처에 맞게 조정):
//  * 각 인물 = 하나의 노드. 부부도 각자 독립 노드(양가 부모 독립).
//  * 세대(generation)로 y행을 정한다: self=0, 부모=-1, 조부모=-2, 자식=+1 ...
//    배우자는 같은 세대. (작을수록 위 = 조상)
//  * BFS로 self(없으면 입력 첫 멤버)에서 모든 인물에 세대를 부여한다.
//    여러 컴포넌트(고립 멤버 포함)도 누락 없이 각자 적절한 세대에 포함한다.
//  * x 좌표: 부부는 인접 배치, 자식들은 부모 부부의 중앙 아래로 균등 분기.
//    서브트리 폭을 재귀로 계산해 같은 세대 내 겹침을 방지한다.
//  * 다중 부모/양가가 있으므로 트리가 아닌 DAG. 자식은 "첫 부모(부부)" 아래에
//    1차 배치하고, 나머지 부모 관계는 연결선으로만 표현한다(교차 허용).
//
// 출력 FamilyLayout 구조는 부부형과 동일 — TreeNode.tier에 세대값을 담는다.
// ════════════════════════════════════════════════════════════════════
class LineageTreeLayout {
  LineageTreeLayout({
    required this.memberIds,
    required this.parentRels,
    required this.spouseRels,
    this.selfId,
    Map<String, String?>? birthDates,
    this.cardW = 124,
    this.cardH = 124,
    this.hGap = 36, // 같은 세대 인접 단위 사이 가로 여백
    this.coupleGap = 20, // 부부 두 카드 사이 여백
    this.vGap = 80, // 세대 간 세로 여백
  }) : _ordering = _BirthOrdering(memberIds, birthDates ?? const {});

  final List<String> memberIds;
  final List<Map<String, dynamic>> parentRels;
  final List<Map<String, dynamic>> spouseRels;
  final String? selfId;

  /// 형제/자식 출생 순서(생년월일 오름차순) 정렬기.
  final _BirthOrdering _ordering;

  final double cardW;
  final double cardH;
  final double hGap;
  final double coupleGap;
  final double vGap;

  late final Set<String> _ids = memberIds.toSet();

  // 관계 인덱스 (유효 멤버만).
  final Map<String, List<String>> _spousesOf = {};
  final Map<String, List<String>> _parentsOf = {};
  final Map<String, List<String>> _childrenOf = {};
  final List<SpouseLink> _spouseLinks = [];
  final List<ParentChildLink> _parentLinks = [];

  void _buildIndex() {
    for (final s in spouseRels) {
      final a = s['a_id'] as String?;
      final b = s['b_id'] as String?;
      if (a == null || b == null) continue;
      if (!_ids.contains(a) || !_ids.contains(b)) continue;
      _spousesOf.putIfAbsent(a, () => []);
      _spousesOf.putIfAbsent(b, () => []);
      if (!_spousesOf[a]!.contains(b)) _spousesOf[a]!.add(b);
      if (!_spousesOf[b]!.contains(a)) _spousesOf[b]!.add(a);
      _spouseLinks.add(SpouseLink(aId: a, bId: b));
    }
    for (final r in parentRels) {
      final p = r['parent_id'] as String?;
      final c = r['child_id'] as String?;
      if (p == null || c == null) continue;
      if (!_ids.contains(p) || !_ids.contains(c)) continue;
      _parentsOf.putIfAbsent(c, () => []);
      _childrenOf.putIfAbsent(p, () => []);
      if (!_parentsOf[c]!.contains(p)) _parentsOf[c]!.add(p);
      if (!_childrenOf[p]!.contains(c)) _childrenOf[p]!.add(c);
      _parentLinks.add(ParentChildLink(parentId: p, childId: c));
    }
  }

  // ── 중심 인물(self) 결정 ──────────────────────────
  // selfId가 유효 멤버면 그것을, 아니면 입력 첫 멤버를 중심으로 본다.
  String? get _center {
    if (memberIds.isEmpty) return null;
    if (selfId != null && _ids.contains(selfId)) return selfId;
    return memberIds.first;
  }

  // ── 족보형 제외 집합: 중심 배우자의 부모(및 그 위 조상·그들의 다른 후손) ──
  //
  // 족보형은 "나 중심" 직계 위주이므로, 중심 본인의 배우자는 같은 세대 옆에
  // 표시하되 그 배우자의 부모/조상 라인은 트리에서 제외한다.
  //  1. 중심 배우자(들)에서 부모 간선을 위로만 따라가 "배우자 조상" 집합을 모은다.
  //  2. 이 조상들의 다른 후손(배우자의 형제 등)도 위로 끌려온 라인이므로 함께 제외.
  //  3. 단, 중심 본인의 직계 라인(self에서 배우자 위로 가지 않고 도달하는 노드:
  //     self 조상·후손·형제·공동 자식 등)에 속한 노드는 절대 제외하지 않는다
  //     (교차혼 등으로 양쪽에 걸친 인물 보호). 이 보호 노드를 만나면 하향 확장도 멈춘다.
  // 반환: 트리에서 완전히 빼야 할(노드·세대·연결선 모두) 멤버 집합.
  Set<String> _lineageExcluded() {
    final center = _center;
    if (center == null) return const {};
    final centerSpouses = _spousesOf[center] ?? const [];
    if (centerSpouses.isEmpty) return const {};

    // (3) 보호 집합: self에서 시작해 배우자의 "부모"로는 올라가지 않고 도달하는 노드.
    //     self의 조상·후손·형제·공동 자식과 배우자 본인을 포함한다.
    final keep = <String>{};
    final kq = <String>[center];
    keep.add(center);
    while (kq.isNotEmpty) {
      final cur = kq.removeAt(0);
      final isCenterSpouse = cur != center && centerSpouses.contains(cur);
      for (final sp in _spousesOf[cur] ?? const []) {
        if (keep.add(sp)) kq.add(sp);
      }
      // 중심 배우자에서는 그 부모(조상)로 올라가지 않는다.
      if (!isCenterSpouse) {
        for (final p in _parentsOf[cur] ?? const []) {
          if (keep.add(p)) kq.add(p);
        }
      }
      for (final c in _childrenOf[cur] ?? const []) {
        if (keep.add(c)) kq.add(c);
      }
    }

    // (1) 배우자 조상: 중심 배우자에서 부모 간선만 위로. (보호 노드는 제외)
    final excluded = <String>{};
    final aq = <String>[];
    for (final sp in centerSpouses) {
      for (final p in _parentsOf[sp] ?? const []) {
        if (keep.contains(p)) continue;
        if (excluded.add(p)) aq.add(p);
      }
    }
    while (aq.isNotEmpty) {
      final cur = aq.removeAt(0);
      for (final p in _parentsOf[cur] ?? const []) {
        if (keep.contains(p)) continue;
        if (excluded.add(p)) aq.add(p);
      }
    }

    // (2) 배우자 조상들의 다른 후손(배우자 형제 등)·그 배우자도 하향 확장 제외.
    //     보호 노드(self 라인)에 닿으면 더 내려가지 않는다.
    final dq = excluded.toList();
    while (dq.isNotEmpty) {
      final cur = dq.removeAt(0);
      for (final c in _childrenOf[cur] ?? const []) {
        if (keep.contains(c)) continue;
        if (excluded.add(c)) dq.add(c);
      }
      for (final s in _spousesOf[cur] ?? const []) {
        if (keep.contains(s)) continue;
        if (excluded.add(s)) dq.add(s);
      }
    }

    return excluded;
  }

  // ── 세대 부여 (BFS) ──────────────────────────────
  // self(또는 시작점)에서 시작해 부모=-1, 자식=+1, 배우자=동일로 전파.
  // 여러 컴포넌트가 있으면 미방문 노드를 새 시작점으로 반복.
  // [excluded]: 트리에서 제외할 멤버(족보형의 배우자 조상). 세대를 부여하지 않아
  //   노드·연결선·고립영역 어디에도 등장하지 않는다.
  Map<String, int> _assignGenerations(Set<String> excluded) {
    final gen = <String, int>{};

    String? pickStart(Set<String> remaining) {
      if (remaining.isEmpty) return null;
      if (selfId != null && remaining.contains(selfId)) return selfId;
      // 결정적 순서: memberIds 입력 순서 우선.
      for (final id in memberIds) {
        if (remaining.contains(id)) return id;
      }
      return remaining.first;
    }

    final remaining = Set<String>.from(memberIds)..removeAll(excluded);
    while (remaining.isNotEmpty) {
      final start = pickStart(remaining)!;
      gen[start] = 0;
      final queue = <String>[start];
      while (queue.isNotEmpty) {
        final cur = queue.removeAt(0);
        remaining.remove(cur);
        final g = gen[cur]!;
        for (final sp in _spousesOf[cur] ?? const []) {
          if (excluded.contains(sp)) continue;
          if (!gen.containsKey(sp)) {
            gen[sp] = g;
            queue.add(sp);
          }
        }
        for (final p in _parentsOf[cur] ?? const []) {
          if (excluded.contains(p)) continue;
          if (!gen.containsKey(p)) {
            gen[p] = g - 1;
            queue.add(p);
          }
        }
        for (final c in _childrenOf[cur] ?? const []) {
          if (excluded.contains(c)) continue;
          if (!gen.containsKey(c)) {
            gen[c] = g + 1;
            queue.add(c);
          }
        }
      }
    }
    return gen;
  }

  // ── 부부/단독 단위 구성 ──────────────────────────
  // 한 인물은 정확히 하나의 단위에만 속한다. 다혼이면 첫 배우자만 같은 단위.
  List<CoupleUnit> _buildCouples(Map<String, int> gen) {
    final assigned = <String>{};
    final couples = <CoupleUnit>[];
    for (final id in memberIds) {
      if (assigned.contains(id)) continue;
      // 세대가 부여되지 않은 멤버(족보형 배우자 조상)는 단위에서 제외.
      if (!gen.containsKey(id)) continue;
      final spouses = _spousesOf[id] ?? const [];
      // 같은 세대이고 아직 배정 안 된 첫 배우자와 묶는다.
      String? mate;
      for (final s in spouses) {
        if (!assigned.contains(s) && gen.containsKey(s) && gen[s] == gen[id]) {
          mate = s;
          break;
        }
      }
      if (mate != null) {
        couples.add(CoupleUnit([id, mate]));
        assigned.add(id);
        assigned.add(mate);
      } else {
        couples.add(CoupleUnit([id]));
        assigned.add(id);
      }
    }
    return couples;
  }

  double _unitWidth(CoupleUnit u) {
    if (u.members.length == 2) return cardW * 2 + coupleGap;
    return cardW;
  }

  /// 레이아웃 계산 실행.
  FamilyLayout layout() {
    _buildIndex();

    if (memberIds.isEmpty) {
      return FamilyLayout(
        nodes: const {},
        couples: const [],
        parentLinks: const [],
        spouseLinks: const [],
        width: 0,
        height: 0,
        cardW: cardW,
        cardH: cardH,
      );
    }

    // 족보형: 중심 배우자의 부모/조상 라인을 트리에서 제외.
    final excluded = _lineageExcluded();
    final gen = _assignGenerations(excluded);
    final couples = _buildCouples(gen);

    // 단위 → 세대.
    final unitGen = <CoupleUnit, int>{};
    for (final u in couples) {
      unitGen[u] = gen[u.members.first] ?? 0;
    }

    // 멤버 → 단위.
    final unitOf = <String, CoupleUnit>{};
    for (final u in couples) {
      for (final m in u.members) {
        unitOf[m] = u;
      }
    }

    // 자식 단위의 1차 부모 단위 결정 (DAG; 자식은 "첫 부모" 아래에만 1차 배치).
    final primaryParentUnit = <CoupleUnit, CoupleUnit?>{};
    for (final u in couples) {
      CoupleUnit? best;
      int bestGen = 1 << 30;
      for (final m in u.members) {
        for (final p in _parentsOf[m] ?? const []) {
          final pu = unitOf[p];
          if (pu == null || pu == u) continue;
          final pg = unitGen[pu]!;
          if (pg < bestGen) {
            bestGen = pg;
            best = pu;
          }
        }
      }
      primaryParentUnit[u] = best;
    }

    // 부모 단위 → 자식 단위들 (1차 자식만).
    final childUnitsOf = <CoupleUnit, List<CoupleUnit>>{};
    final roots = <CoupleUnit>[];
    for (final u in couples) {
      final pu = primaryParentUnit[u];
      if (pu == null) {
        roots.add(u);
      } else {
        childUnitsOf.putIfAbsent(pu, () => []).add(u);
      }
    }

    // 자식 단위들을 출생 순서(생년월일 오름차순, 연장자 먼저=왼쪽)로 정렬.
    // 부부 단위는 "혈통 자식"(해당 부모의 친자)의 생년월일을 단위 대표값으로 쓴다.
    String childAnchor(CoupleUnit u, CoupleUnit parent) {
      for (final m in u.members) {
        final parents = _parentsOf[m] ?? const [];
        if (parents.any((p) => parent.members.contains(p))) return m;
      }
      return u.members.first;
    }

    childUnitsOf.forEach((pu, kids) {
      kids.sort((a, b) =>
          _ordering.compare(childAnchor(a, pu), childAnchor(b, pu)));
    });

    // ── 재귀로 서브트리 폭 계산 후 x 배치 ──────────────
    final subtreeLeft = <CoupleUnit, double>{};
    final unitX = <CoupleUnit, double>{}; // 단위 중심 x

    double cursor = 0; // 현재 배치 가로 위치 (다음 leaf의 left)

    void place(CoupleUnit u) {
      final children = childUnitsOf[u] ?? const [];
      final uw = _unitWidth(u);
      if (children.isEmpty) {
        subtreeLeft[u] = cursor;
        unitX[u] = cursor + uw / 2;
        cursor += uw + hGap;
        return;
      }
      final startCursor = cursor;
      for (final c in children) {
        place(c);
      }
      // 자식들의 중심 평균으로 부모 중심 결정.
      final firstC = unitX[children.first]!;
      final lastC = unitX[children.last]!;
      final center = (firstC + lastC) / 2;
      subtreeLeft[u] = startCursor;
      unitX[u] = center;
      // 부모 단위가 자식 전체 폭보다 넓으면 cursor를 보정.
      final childrenRight = cursor - hGap;
      final parentRight = center + uw / 2;
      if (parentRight > childrenRight) {
        cursor = parentRight + hGap;
      }
    }

    for (final r in roots) {
      place(r);
    }

    // ── 세대별 y, 단위 내 멤버 x 확정 ──────────────────
    final genList = unitGen.values.toList()..sort();
    final minGen = genList.isEmpty ? 0 : genList.first;

    final nodes = <String, TreeNode>{};
    double maxRight = 0;
    double maxBottom = 0;

    for (final u in couples) {
      final centerX = unitX[u]!;
      final g = unitGen[u]!;
      final rowIndex = g - minGen; // 0부터 시작 (위→아래)
      final y = rowIndex * (cardH + vGap);
      final uw = _unitWidth(u);
      var left = centerX - uw / 2;

      for (final m in u.members) {
        final node = TreeNode(m)
          ..tier = g
          ..x = left
          ..y = y;
        nodes[m] = node;
        left += cardW + coupleGap;
        if (node.x + cardW > maxRight) maxRight = node.x + cardW;
        if (node.y + cardH > maxBottom) maxBottom = node.y + cardH;
      }
    }

    // 음수 좌표 보정 + 여백.
    const margin = 32.0;
    double minX = double.infinity;
    for (final n in nodes.values) {
      if (n.x < minX) minX = n.x;
    }
    if (minX == double.infinity) minX = 0;
    final shiftX = margin - minX;
    for (final n in nodes.values) {
      n.x += shiftX;
      n.y += margin;
    }

    // 제외된 멤버(노드 없음)가 끼인 연결선은 데이터에서도 제거.
    final parentLinks = [
      for (final l in _parentLinks)
        if (nodes.containsKey(l.parentId) && nodes.containsKey(l.childId)) l
    ];
    final spouseLinks = [
      for (final l in _spouseLinks)
        if (nodes.containsKey(l.aId) && nodes.containsKey(l.bId)) l
    ];

    return FamilyLayout(
      nodes: nodes,
      couples: couples,
      parentLinks: parentLinks,
      spouseLinks: spouseLinks,
      width: maxRight + shiftX + margin,
      height: maxBottom + margin * 2,
      cardW: cardW,
      cardH: cardH,
    );
  }
}
