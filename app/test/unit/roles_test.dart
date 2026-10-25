import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/core/auth/roles.dart';

void main() {
  group('파싱(fail-closed)', () {
    test('approval_status 누락·알 수 없는 값 → pending', () {
      expect(ApprovalStatus.fromWire(null), ApprovalStatus.pending);
      expect(ApprovalStatus.fromWire('weird'), ApprovalStatus.pending);
      expect(ApprovalStatus.fromWire('approved'), ApprovalStatus.approved);
      expect(ApprovalStatus.fromWire('rejected'), ApprovalStatus.rejected);
    });

    test('roles 누락·빈 배열·모르는 값 → {visitor}', () {
      expect(Role.parseList(null), {Role.visitor});
      expect(Role.parseList(const []), {Role.visitor});
      expect(Role.parseList(const ['admin', 1]), {Role.visitor});
      expect(Role.parseList(const ['member', 'leader']), {Role.member, Role.leader});
    });

    test('역할 상수 7종(기본 5 + 보조 2)과 서버 값', () {
      expect(Role.values.map((r) => r.wire),
          ['visitor', 'member', 'deacon', 'pastor', 'sysadmin', 'leader', 'clerk']);
      expect(Role.values.where((r) => r.isBase).length, 5);
    });

    test('MemberAccess.fromJson — 세바스찬 /me(필드 없음)는 방문자', () {
      final a = MemberAccess.fromJson(const {'id': 'u1', 'nickname': 'x'});
      expect(a, MemberAccess.visitor);
      expect(isApprovedMember(a), isFalse);
    });
  });

  group('가드 함수', () {
    MemberAccess approved(Set<Role> roles, {bool full = false}) =>
        MemberAccess(status: ApprovalStatus.approved, roles: roles, isFullMember: full);

    test('승인 전에는 역할이 있어도 교인 아님', () {
      const a = MemberAccess(status: ApprovalStatus.pending, roles: {Role.pastor});
      expect(isApprovedMember(a), isFalse);
      expect(canAccessAdminConsole(a), isFalse);
    });

    test('승인 + 보조 역할만(조장) → 교인 아님', () {
      expect(isApprovedMember(approved({Role.leader})), isFalse);
    });

    test('성도: 교인 O, 관리자·콘텐츠·명부 X', () {
      final a = approved({Role.member});
      expect(isApprovedMember(a), isTrue);
      expect(canAccessAdminConsole(a), isFalse);
      expect(canManageContent(a), isFalse);
      expect(canManageDirectory(a), isFalse);
      expect(canAccessFullMemberSpace(a), isFalse);
    });

    test('정회원 플래그 → 정회원 모임 O', () {
      expect(canAccessFullMemberSpace(approved({Role.member}, full: true)), isTrue);
    });

    test('집사: 콘텐츠 관리 O, 관리자 콘솔 X', () {
      final a = approved({Role.deacon});
      expect(canManageContent(a), isTrue);
      expect(canAccessAdminConsole(a), isFalse);
    });

    test('담임목사·시스템 관리자: 관리자 콘솔·명부 O', () {
      for (final r in [Role.pastor, Role.sysadmin]) {
        final a = approved({r});
        expect(canAccessAdminConsole(a), isTrue, reason: r.wire);
        expect(canManageDirectory(a), isTrue, reason: r.wire);
      }
    });

    test('서기·조장 보조 권한(성도와 다중 역할)', () {
      expect(canWriteAssemblyMinutes(approved({Role.member, Role.clerk})), isTrue);
      expect(canWriteAssemblyMinutes(approved({Role.member})), isFalse);
      expect(canLeadCellGroup(approved({Role.member, Role.leader})), isTrue);
    });
  });
}
