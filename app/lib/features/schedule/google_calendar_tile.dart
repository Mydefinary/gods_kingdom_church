import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';

/// 설정 화면 "캘린더" 섹션의 Google 캘린더 연결 타일.
///
/// 책임 분리: 자체적으로 GET /calendar/google/status를 조회해 상태를 보관하고,
/// 연결/해제/가져오기 액션을 서버 엔드포인트로 위임한다(서버가 단일 진실 소스).
/// OAuth 동의는 외부 브라우저(url_launcher externalApplication)로 위임하고,
/// 콜백은 서버 브라우저 라우트가 처리하므로 앱은 "연결 확인"으로 상태만 재조회한다.
///
/// 상태 분기:
///  - configured==false  → 비활성 "준비 중" 타일.
///  - allowed==false      → 잠금 아이콘 + 유료 안내, 탭 시 /billing.
///  - connected==true     → 연결됨(이메일 표시) + 일정 가져오기 + 연결 해제.
///  - allowed && !connected→ "탭하여 연결" → 외부 브라우저 동의 → 연결 확인.
class GoogleCalendarTile extends ConsumerStatefulWidget {
  const GoogleCalendarTile({super.key});

  @override
  ConsumerState<GoogleCalendarTile> createState() => _GoogleCalendarTileState();
}

class _GoogleCalendarTileState extends ConsumerState<GoogleCalendarTile> {
  /// 최초 1회 status 로딩 여부. true면 스피너 타일.
  bool _loading = true;

  /// status 조회 실패(네트워크 등). 재시도 affordance를 표시.
  bool _loadError = false;

  // GET /calendar/google/status 응답 필드.
  bool _configured = false;
  bool _connected = false;
  bool _allowed = false;
  String? _accountEmail;

  /// 액션(연결 시작·해제·가져오기) 진행 중 — 중복 탭 방지 + 스피너.
  bool _busy = false;

  /// 외부 브라우저로 동의 페이지를 연 직후 true → "연결 확인" 버튼 노출.
  bool _awaitingConsent = false;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// GET /calendar/google/status → 상태 갱신. 실패 시 _loadError.
  Future<void> _fetchStatus() async {
    try {
      final r = await ref.read(apiClientProvider).get('/calendar/google/status');
      if (!mounted) return;
      setState(() {
        _configured = r['configured'] == true;
        _connected = r['connected'] == true;
        _allowed = r['allowed'] == true;
        _accountEmail = r['google_account_email'] as String?;
        _loading = false;
        _loadError = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = true;
      });
    }
  }

  /// "연결 확인" — 동의 후 상태 재조회. 스피너 동안 중복 방지.
  Future<void> _recheck() async {
    if (_busy) return;
    setState(() => _busy = true);
    await _fetchStatus();
    if (mounted) {
      setState(() {
        _busy = false;
        // 연결됐으면 동의 대기 힌트 해제.
        if (_connected) _awaitingConsent = false;
      });
    }
  }

  /// GET /calendar/google/oauth/start → authorization_url을 외부 브라우저로 연다.
  /// 성공 시 동의 대기 힌트 + "연결 확인" 노출. 403/503/기타는 안내만.
  Future<void> _startConnect() async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      final r =
          await ref.read(apiClientProvider).get('/calendar/google/oauth/start');
      final url = r['authorization_url'] as String?;
      if (url == null || url.isEmpty) {
        _snack(l10n.calendarGenericError);
        return;
      }
      // canLaunchUrl는 의도적으로 호출하지 않는다(iOS LSApplicationQueriesSchemes
      // 불필요). launchUrl의 반환값/예외로 실패를 판정한다.
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      if (ok) {
        setState(() => _awaitingConsent = true);
        _snack(l10n.calendarConnectingHint);
      } else {
        _snack(l10n.calendarOpenBrowserFailed);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 403) {
        _snack(l10n.calendarPlanLocked);
        context.push('/billing');
      } else if (e.status == 503) {
        _snack(l10n.calendarNotConfigured);
      } else {
        _snack(l10n.calendarGenericError);
      }
    } catch (_) {
      if (mounted) _snack(l10n.calendarOpenBrowserFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 연결 해제 — 확인 다이얼로그 후 DELETE /calendar/google/connection(204·멱등).
  Future<void> _disconnect() async {
    if (_busy) return;
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.calendarDisconnectConfirmTitle),
        content: Text(l10n.calendarDisconnectConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.calendarDisconnect),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).delete('/calendar/google/connection');
      if (mounted) _snack(l10n.calendarDisconnected);
      await _fetchStatus();
    } on ApiException {
      if (mounted) _snack(l10n.calendarGenericError);
    } catch (_) {
      if (mounted) _snack(l10n.calendarGenericError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 기존 일정 가져오기 — POST /calendar/google/import.
  /// imported>0 → 건수 안내, 0 → "가져올 새 일정이 없어요".
  /// 409(미연결/재인증 필요) → 상태 재조회 후 안내, 403/503/기타는 안내만.
  Future<void> _import() async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      final r = await ref
          .read(apiClientProvider)
          .post('/calendar/google/import', <String, dynamic>{});
      if (!mounted) return;
      final imported = (r['imported'] as num?)?.toInt() ?? 0;
      if (imported > 0) {
        _snack(l10n.calendarImportResult(imported));
      } else {
        _snack(l10n.calendarImportEmpty);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 409) {
        // 연결이 끊겼거나 재인증 필요 — 상태를 다시 반영.
        await _fetchStatus();
        if (mounted) _snack(l10n.calendarReconnectNeeded);
      } else if (e.status == 403) {
        _snack(l10n.calendarPlanLocked);
      } else if (e.status == 503) {
        _snack(l10n.calendarNotConfigured);
      } else {
        _snack(l10n.calendarGenericError);
      }
    } catch (_) {
      if (mounted) _snack(l10n.calendarGenericError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    if (_loading) {
      return ListTile(
        leading: const Icon(Icons.calendar_month_outlined),
        title: Text(l10n.calendarGoogleTitle),
        trailing: const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    // 조회 실패 — 새로고침 affordance.
    if (_loadError) {
      return ListTile(
        leading: const Icon(Icons.calendar_month_outlined),
        title: Text(l10n.calendarGoogleTitle),
        subtitle: Text(l10n.calendarGenericError),
        trailing: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
        onTap: _busy ? null : _recheck,
      );
    }

    // 미설정 — 비활성 "준비 중".
    if (!_configured) {
      return ListTile(
        enabled: false,
        leading: const Icon(Icons.calendar_month_outlined),
        title: Text(l10n.calendarGoogleTitle),
        subtitle: Text(l10n.calendarNotConfigured),
      );
    }

    // 유료 플랜 아님 — 잠금 + 업그레이드 유도.
    if (!_allowed) {
      return ListTile(
        leading: const Icon(Icons.lock_outline),
        title: Text(l10n.calendarGoogleTitle),
        subtitle: Text(l10n.calendarPlanLocked),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/billing'),
      );
    }

    // 연결됨 — 이메일 표시 + 가져오기 + 해제.
    if (_connected) {
      final subtitle = (_accountEmail != null && _accountEmail!.isNotEmpty)
          ? _accountEmail!
          : l10n.calendarConnectedSubtitle;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(Icons.event_available, color: scheme.primary),
            title: Text(l10n.calendarGoogleTitle),
            subtitle: Text(subtitle),
            trailing: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(l10n.calendarImport),
            enabled: !_busy,
            onTap: _busy ? null : _import,
          ),
          ListTile(
            leading: Icon(Icons.link_off, color: scheme.error),
            title: Text(
              l10n.calendarDisconnect,
              style: TextStyle(color: scheme.error),
            ),
            enabled: !_busy,
            onTap: _busy ? null : _disconnect,
          ),
        ],
      );
    }

    // 연결 가능하나 미연결 — 탭하여 연결 + (동의 후) 연결 확인.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          leading: const Icon(Icons.calendar_month_outlined),
          title: Text(l10n.calendarGoogleTitle),
          subtitle:
              Text(_awaitingConsent ? l10n.calendarConnectingHint : l10n.calendarConnectSubtitle),
          trailing: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.calendarConnectAction),
          enabled: !_busy,
          onTap: _busy ? null : _startConnect,
        ),
        if (_awaitingConsent)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _recheck,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.calendarCheckConnection),
              ),
            ),
          ),
      ],
    );
  }
}
