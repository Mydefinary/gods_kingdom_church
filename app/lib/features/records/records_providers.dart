import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_controller.dart';
import 'family_tree_layout.dart';

/// 기록 허브는 조회 전용 — 입력은 채팅 한 줄이 유일한 UI (제품 원칙).
/// 화면 진입마다 새로 불러오도록 autoDispose.

/// 구성원 사진 바이트. path = photo_url 값("/family/members/{id}/photo").
/// autoDispose 없이 family로 캐시 유지 — 사진 변경 후 ref.invalidate(memberPhotoProvider(path))로 갱신.
final memberPhotoProvider =
    FutureProvider.family<Uint8List?, String>((ref, path) async {
  return ref.read(apiClientProvider).getBytes(path);
});

final familyTreeProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/family/tree');
});

/// 공유받은 다른 사용자(owner)의 가계도(BL-11). owner_id로 조회.
/// approved+미만료 grant가 없으면 서버가 403을 던지므로 호출 측에서 안내.
/// 화면 진입마다 새로 불러오도록 autoDispose.
final ownerFamilyTreeProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, ownerId) async {
  return ref
      .read(apiClientProvider)
      .get('/family/tree', query: {'owner': ownerId});
});

/// 가계도 레이아웃 모드(부부형/족보형). shared_preferences로 영속.
/// 키: family_tree_layout_mode, 기본값: 'couple'.
const familyTreeLayoutModeKey = 'family_tree_layout_mode';

FamilyTreeLayoutMode _modeFromString(String? s) =>
    s == 'lineage' ? FamilyTreeLayoutMode.lineage : FamilyTreeLayoutMode.couple;

String _modeToString(FamilyTreeLayoutMode m) =>
    m == FamilyTreeLayoutMode.lineage ? 'lineage' : 'couple';

class FamilyTreeLayoutModeNotifier extends Notifier<FamilyTreeLayoutMode> {
  @override
  FamilyTreeLayoutMode build() {
    ref.onDispose(() => _disposed = true);
    _load();
    return FamilyTreeLayoutMode.couple;
  }

  bool _disposed = false;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return; // 비동기 로드 중 dispose되면 state 갱신 생략.
    final loaded = _modeFromString(prefs.getString(familyTreeLayoutModeKey));
    if (loaded != state) state = loaded;
  }

  Future<void> setMode(FamilyTreeLayoutMode mode) async {
    if (mode == state) return;
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(familyTreeLayoutModeKey, _modeToString(mode));
  }
}

final familyTreeLayoutModeProvider =
    NotifierProvider<FamilyTreeLayoutModeNotifier, FamilyTreeLayoutMode>(
        FamilyTreeLayoutModeNotifier.new);

/// 다가오는 가족 생일 (음력은 서버가 양력 환산). 홈 위젯·가족 화면에서 공유.
final upcomingBirthdaysProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/family/upcoming_birthdays?within_days=365');
  return [for (final b in res['birthdays'] as List) (b as Map).cast<String, dynamic>()];
});

final vehiclesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/vehicles');
  return [for (final v in res['vehicles'] as List) (v as Map).cast<String, dynamic>()];
});

final vehicleRecordsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, vehicleId) async {
  final res = await ref.read(apiClientProvider).get('/vehicles/$vehicleId/records');
  return [for (final r in res['records'] as List) (r as Map).cast<String, dynamic>()];
});

final remindersProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/vehicles/reminders');
  return [for (final r in res['reminders'] as List) (r as Map).cast<String, dynamic>()];
});

final conditionsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/health/conditions');
  return [for (final c in res['conditions'] as List) (c as Map).cast<String, dynamic>()];
});

final medicationsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/health/medications');
  return [for (final m in res['medications'] as List) (m as Map).cast<String, dynamic>()];
});
