import 'package:flutter_test/flutter_test.dart';
import 'package:church_app/app/route_guard.dart';
import 'package:church_app/core/auth/auth_controller.dart';
import 'package:church_app/core/auth/roles.dart';

/// 라우터 가드 표(PRD 7.3) — 웹/앱 × 상태 × 경로 조합을 순수 함수로 검증.
void main() {
  const loading = AuthState();
  const out = AuthState(loading: false);
  const pending = AuthState(loading: false, userId: 'u');
  const member = AuthState(
    loading: false,
    userId: 'u',
    access: MemberAccess(status: ApprovalStatus.approved, roles: {Role.member}),
  );
  const fullMember = AuthState(
    loading: false,
    userId: 'u',
    access: MemberAccess(
        status: ApprovalStatus.approved, roles: {Role.member}, isFullMember: true),
  );
  const sysadmin = AuthState(
    loading: false,
    userId: 'u',
    access: MemberAccess(status: ApprovalStatus.approved, roles: {Role.sysadmin}),
  );

  String? go(AuthState a, String path, {bool web = false}) {
    final uri = Uri.parse(path);
    return churchRedirect(auth: a, isWeb: web, uri: uri, location: uri.path);
  }

  test('복원 중에는 스플래시(원래 주소는 from에 보존)', () {
    expect(go(loading, '/home'), '/splash?from=%2Fhome');
    expect(go(loading, '/prayer?tab=2'), '/splash?from=%2Fprayer%3Ftab%3D2');
    expect(go(loading, '/'), '/splash');
    expect(go(loading, '/splash'), isNull);
    expect(go(loading, '/splash?from=%2Fhome'), isNull);
  });

  group('딥링크는 auth 복원(loading)을 거쳐도 사라지지 않는다', () {
    test('loading + /ask → 그대로(웹·앱)', () {
      expect(go(loading, '/ask'), isNull);
      expect(go(loading, '/ask', web: true), isNull);
    });

    test('loading + /login(쿼리 포함) → 그대로', () {
      expect(go(loading, '/login'), isNull);
      expect(go(loading, '/login', web: true), isNull);
      expect(go(loading, '/login?from=%2Fprayer', web: true), isNull);
    });

    test('loading + 약관·비밀번호 재설정·(웹)공개 메뉴 → 그대로', () {
      expect(go(loading, '/legal/privacy'), isNull);
      expect(go(loading, '/forgot-password'), isNull);
      expect(go(loading, '/auth/reset-password?token=t'), isNull);
      expect(go(loading, '/history', web: true), isNull);
      // 앱은 공개 메뉴가 로그인 게이트 뒤 → 스플래시에 보존.
      expect(go(loading, '/history'), '/splash?from=%2Fhistory');
    });

    test('loading + /home(웹) → 복원 후 비로그인이면 예전처럼 로그인', () {
      final splash = go(loading, '/home', web: true);
      expect(splash, '/splash?from=%2Fhome');
      // 복원 완료(비로그인): 스플래시가 보존 주소로 이어가고, 그 주소가 다시 가드를 거친다.
      expect(go(out, splash!, web: true), '/home');
      expect(go(out, '/home', web: true), '/login');
    });

    test('loading + /home(앱) → 복원 후 비로그인이면 로그인, 승인 교인이면 /home', () {
      final splash = go(loading, '/home')!;
      expect(go(out, splash), '/home');
      expect(go(out, '/home'), '/login');
      expect(go(member, splash), '/home');
      expect(go(member, '/home'), isNull);
    });

    test('loading + 교인 경로 → 복원 후 승인 교인이면 그 경로(쿼리 포함)로', () {
      final splash = go(loading, '/settings?x=1')!;
      expect(go(member, splash), '/settings?x=1');
    });

    test('from 없는 스플래시는 예전처럼 공개 홈·로그인·홈', () {
      expect(go(out, '/splash', web: true), '/about');
      expect(go(out, '/splash'), '/login');
      expect(go(member, '/splash'), '/home');
    });

    test('스플래시 from이 외부 주소·스플래시면 무시', () {
      expect(go(out, '/splash?from=%2F%2Fevil.example'), '/login');
      expect(go(out, '/splash?from=https%3A%2F%2Fevil.example'), '/login');
      expect(go(out, '/splash?from=%2Fsplash'), '/login');
    });
  });

  test('약관·비밀번호 재설정은 항상 허용', () {
    for (final a in [out, pending, member]) {
      expect(go(a, '/legal/terms'), isNull);
      expect(go(a, '/forgot-password'), isNull);
      expect(go(a, '/auth/reset-password?token=t'), isNull);
    }
  });

  test('교회에 물어보기(/ask)는 웹·앱 모든 상태에서 공개', () {
    for (final a in [out, pending, member, sysadmin]) {
      expect(go(a, '/ask'), isNull);
      expect(go(a, '/ask', web: true), isNull);
    }
    // 하위 경로는 공개 예외가 아니다(정확히 /ask만).
    expect(go(out, '/ask/x'), '/login?from=%2Fask%2Fx');
  });

  group('비로그인', () {
    test('앱: 루트·공개 메뉴·교인 경로 모두 로그인', () {
      expect(go(out, '/'), '/login');
      expect(go(out, '/about'), '/login?from=%2Fabout');
      expect(go(out, '/prayer'), '/login?from=%2Fprayer');
      expect(go(out, '/login'), isNull);
    });

    test('웹: 루트 → 교회 소개, 공개 메뉴 허용, 교인 경로 → 로그인', () {
      expect(go(out, '/', web: true), '/about');
      for (final p in ['/about', '/history', '/worship', '/community', '/news']) {
        expect(go(out, p, web: true), isNull, reason: p);
      }
      expect(go(out, '/home', web: true), '/login');
      expect(go(out, '/assembly', web: true), '/login?from=%2Fassembly');
    });
  });

  group('승인 대기·거절', () {
    test('앱: 가입 상태 화면만', () {
      expect(go(pending, '/'), '/approval');
      expect(go(pending, '/home'), '/approval');
      expect(go(pending, '/login'), '/approval');
      expect(go(pending, '/approval'), isNull);
    });

    test('웹: 공개 메뉴는 허용, 교인 경로는 가입 상태', () {
      expect(go(pending, '/', web: true), '/about');
      expect(go(pending, '/news', web: true), isNull);
      expect(go(pending, '/prayer', web: true), '/approval');
    });
  });

  group('승인 교인', () {
    test('루트·스플래시·가입 상태 → 홈', () {
      expect(go(member, '/'), '/home');
      expect(go(member, '/splash'), '/home');
      expect(go(member, '/approval'), '/home');
    });

    test('로그인 화면 → from 복귀(내부 경로만)', () {
      expect(go(member, '/login'), '/home');
      expect(go(member, '/login?from=%2Fprayer'), '/prayer');
      expect(go(member, '/login?from=https%3A%2F%2Fevil.example'), '/home');
      expect(go(member, '/login?from=%2F%2Fevil.example'), '/home');
    });

    test('탭 경로 허용, 메신저는 웹에서 차단', () {
      for (final p in ['/home', '/chat', '/prayer', '/cell-groups', '/more', '/assembly']) {
        expect(go(member, p), isNull, reason: p);
      }
      expect(go(member, '/chat', web: true), '/home');
      expect(go(member, '/chat/c1', web: true), '/home');
      expect(go(member, '/prayer', web: true), isNull);
    });

    test('역할 가드: 관리자·정회원·명부', () {
      expect(go(member, '/admin'), '/home');
      expect(go(member, '/admin/templates'), '/home');
      expect(go(member, '/admin/pending'), '/home');
      expect(go(sysadmin, '/admin/pending'), isNull);
      expect(go(sysadmin, '/admin'), isNull);
      expect(go(member, '/full-members'), '/home');
      expect(go(fullMember, '/full-members'), isNull);
      expect(go(member, '/members'), '/home');
      expect(go(sysadmin, '/members'), isNull);
    });

    test('채팅방 하위 멤버 화면은 명부 가드와 무관', () {
      expect(go(member, '/chat/c1/members'), isNull);
    });
  });
}
