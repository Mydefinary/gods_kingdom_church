/// 역할·가입 승인 상태 상수와 권한 가드 함수(UI 단 1차 검사).
///
/// 근거: PRD 5.5(FR-AUTH-02·03·04·06), 7.3, benchmark 5.6.
/// - 역할은 다중 보유 가능(예: 성도 + 조장). 기본 5개 + 보조 2개.
/// - 정회원은 역할이 아니라 `members.is_full_member` 플래그(FR-AUTH-04).
/// - 가입 상태는 pending → approved | rejected. 승인 전·거절은 방문자 권한.
///
/// **이 파일의 가드는 화면 진입(go_router redirect)·메뉴 노출용 UI 검사일 뿐이다.**
/// 데이터 접근 권한의 최종 판단은 항상 서버(API 의존성)가 한다(FR-AUTH-06).
/// 서버 응답에 값이 없거나 알 수 없는 값이면 **가장 낮은 권한**으로 해석한다(fail-closed).
library;

import 'package:flutter/foundation.dart' show setEquals;

/// 교회 앱 역할. [wire]는 서버(API)와 주고받는 문자열 값이다.
enum Role {
  /// 방문자 — 공개 메뉴만. 비로그인·승인 대기·거절 상태의 기본 권한.
  visitor('visitor', '방문자'),

  /// 성도 — 승인된 교인. 교인 공간과 앱 탭 5개.
  member('member', '성도'),

  /// 집사 — 성도 권한 + 콘텐츠 관리(FR-ADM-01).
  deacon('deacon', '집사'),

  /// 담임목사 — 운영 전반 열람·승인, 정회원 지정(FR-ADM-02·03).
  pastor('pastor', '담임목사'),

  /// 시스템 관리자 — 기술 설정·역할 부여·감사 로그·교적부 관리.
  sysadmin('sysadmin', '시스템 관리자'),

  /// (보조) 조장 — 조 모임 관련 권한.
  leader('leader', '조장'),

  /// (보조) 서기 — 회의·공동의회 기록.
  clerk('clerk', '서기');

  const Role(this.wire, this.label);

  /// 서버 직렬화 값.
  final String wire;

  /// 화면 표시용 한국어 이름.
  final String label;

  /// 기본 역할(직분) 여부. 보조 역할(조장·서기)은 false.
  bool get isBase => this != leader && this != clerk;

  /// 서버 문자열 → 역할. 알 수 없는 값은 null(무시).
  static Role? fromWire(String? value) {
    for (final r in Role.values) {
      if (r.wire == value) return r;
    }
    return null;
  }

  /// 서버 `roles` 배열 파싱. 비었거나 형식이 다르면 {visitor}.
  static Set<Role> parseList(Object? raw) {
    final out = <Role>{};
    if (raw is List) {
      for (final v in raw) {
        final r = fromWire(v is String ? v : null);
        if (r != null) out.add(r);
      }
    }
    return out.isEmpty ? {Role.visitor} : out;
  }
}

/// 승인된 교인으로 취급하는 기본 역할(성도 이상).
const memberRoles = {Role.member, Role.deacon, Role.pastor, Role.sysadmin};

/// 가입 승인 상태(FR-AUTH-02).
enum ApprovalStatus {
  pending('pending', '승인 대기'),
  approved('approved', '승인됨'),
  rejected('rejected', '거절');

  const ApprovalStatus(this.wire, this.label);
  final String wire;
  final String label;

  /// 서버 문자열 → 상태. 값이 없거나 알 수 없으면 pending(fail-closed).
  static ApprovalStatus fromWire(String? value) {
    for (final s in ApprovalStatus.values) {
      if (s.wire == value) return s;
    }
    return ApprovalStatus.pending;
  }
}

/// 로그인한 사용자의 권한 스냅샷. [AuthState]가 보유한다.
class MemberAccess {
  const MemberAccess({
    this.status = ApprovalStatus.pending,
    this.roles = const {Role.visitor},
    this.isFullMember = false,
  });

  /// 서버 사용자 객체(/me 또는 로그인 응답의 user)에서 파싱.
  /// 기대 필드: `approval_status`, `roles`, `is_full_member`(서버 계약 확정 전 가정).
  factory MemberAccess.fromJson(Map<String, dynamic> j) => MemberAccess(
        status: ApprovalStatus.fromWire(j['approval_status'] as String?),
        roles: Role.parseList(j['roles']),
        isFullMember: j['is_full_member'] == true,
      );

  /// 비로그인 사용자.
  static const visitor = MemberAccess();

  final ApprovalStatus status;
  final Set<Role> roles;
  final bool isFullMember;

  bool has(Role r) => roles.contains(r);

  @override
  bool operator ==(Object other) =>
      other is MemberAccess &&
      other.status == status &&
      other.isFullMember == isFullMember &&
      setEquals(other.roles, roles);

  @override
  int get hashCode => Object.hash(status, isFullMember, Object.hashAllUnordered(roles));
}

// ---------------------------------------------------------------------------
// 가드 함수 — 라우터 redirect·메뉴 노출에서 사용. 모두 "승인됨"을 전제로 한다.
// ---------------------------------------------------------------------------

/// 승인 교인(성도 이상) — 하단 탭 5개·교인 공간 진입.
bool isApprovedMember(MemberAccess a) =>
    a.status == ApprovalStatus.approved && a.roles.any(memberRoles.contains);

/// 관리자 콘솔(가입 승인 큐·역할 부여 등) — 담임목사·시스템 관리자(FR-ADM-02·03).
bool canAccessAdminConsole(MemberAccess a) =>
    isApprovedMember(a) && (a.has(Role.pastor) || a.has(Role.sysadmin));

/// 콘텐츠 관리(공지·주보·행사·타임라인·설교) — 시스템 관리자·집사·담임목사(FR-ADM-01).
bool canManageContent(MemberAccess a) =>
    isApprovedMember(a) &&
    (a.has(Role.sysadmin) || a.has(Role.deacon) || a.has(Role.pastor));

/// 정회원 모임(공지·자료실) — `is_full_member` 보유자. 담임목사는 지정 권한자라 포함.
bool canAccessFullMemberSpace(MemberAccess a) =>
    isApprovedMember(a) && (a.isFullMember || a.has(Role.pastor));

/// 교인 명부 전체(후속 선택 모듈, FR-CHR-04) — 담임목사·시스템 관리자.
bool canManageDirectory(MemberAccess a) =>
    isApprovedMember(a) && (a.has(Role.pastor) || a.has(Role.sysadmin));

/// 공동의회 회의록 작성(서기)·확정(담임목사) — FR-ASM-04.
bool canWriteAssemblyMinutes(MemberAccess a) =>
    isApprovedMember(a) && (a.has(Role.clerk) || a.has(Role.pastor));

/// 조 모임 운영(나눔 질문 추가·조원 모아보기) — 조장·담임목사(FR-GRP-03, FR-PRY-04).
bool canLeadCellGroup(MemberAccess a) =>
    isApprovedMember(a) && (a.has(Role.leader) || a.has(Role.pastor));
