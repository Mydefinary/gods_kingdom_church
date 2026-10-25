import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/app_lock_controller.dart';
import '../../core/auth/apple_sign_in_service.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/google_sign_in_service.dart';
import '../../core/auth/kakao_sign_in_service.dart';
import '../../core/i18n/locale_controller.dart';
import '../admin/admin_providers.dart';
import '../contacts/dm_request_providers.dart';
import '../onboarding/onboarding.dart';
import '../schedule/google_calendar_tile.dart';
import 'language_picker.dart';

/// 설정 화면 — 프로필(내 정보)에서 분리한 앱 설정 모음.
/// 알림·계정 연동·잠금·언어·DM 요청·차단·라이선스 등과 위험 영역(로그아웃·회원 탈퇴).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// 진행 중인 소셜 연동 provider('google'/'apple'/'kakao'). 중복 탭·중복 안내 방지.
  String? _linkingProvider;
  bool _deletingAccount = false;

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// "모두 대화 가능" 토글 — 켜면 누구나 바로 DM, 끄면(기본) 대화 요청 승인 필요.
  Future<void> _setAllowAllDm(bool value) async {
    try {
      await ref.read(apiClientProvider).patch('/me', {'allow_all_dm': value});
      ref.invalidate(meProvider);
    } catch (e) {
      if (mounted) _snack(context.l10n.profileSettingsSaveFailed('$e'));
    }
  }

  /// 봇 발화 이모지 사용 정도(BL-43) — 'minimal'/'balanced'/'rich'.
  /// Family 등급 이상에서만 변경 가능(서버가 게이트, 앱은 UI로 잠금).
  Future<void> _setEmojiLevel(String value) async {
    try {
      await ref.read(apiClientProvider).patch('/me', {'emoji_level': value});
      ref.invalidate(meProvider);
    } catch (e) {
      if (mounted) _snack(context.l10n.profileSettingsSaveFailed('$e'));
    }
  }

  /// 로그인한 상태에서 기존 계정에 소셜 계정을 연동한다.
  /// 흐름: 해당 소셜 sign-in 서비스로 토큰 획득 → authProvider.linkSocial 호출.
  /// 성공 → "{이름} 계정이 연동되었어요". 409 → 이미 다른 계정 연결. 503 → 준비 중.
  /// 사용자가 취소(각 서비스의 Cancelled)하면 안내 없이 조용히 무시.
  Future<void> _linkSocial(String provider) async {
    if (_linkingProvider != null) return; // 다른 연동 진행 중.
    final label = _providerLabel(context, provider);
    setState(() => _linkingProvider = provider);
    try {
      final token = await _obtainSocialToken(provider);
      await ref.read(authProvider.notifier).linkSocial(provider, token);
      if (mounted) _snack(context.l10n.profileLinkSuccess(label));
    } on GoogleSignInCancelled {
      // 취소 — 조용히 무시.
    } on AppleSignInCancelled {
      // 취소 — 조용히 무시.
    } on KakaoSignInCancelled {
      // 취소 — 조용히 무시.
    } on ApiException catch (e) {
      if (!mounted) return;
      final l10n = context.l10n;
      if (e.status == 409) {
        _snack(l10n.profileLinkConflict);
      } else if (e.status == 503) {
        _snack(l10n.profileLinkPendingSnack(label));
      } else {
        _snack(l10n.profileLinkFailed(label));
      }
    } catch (_) {
      if (mounted) _snack(context.l10n.profileLinkFailed(label));
    } finally {
      if (mounted) setState(() => _linkingProvider = null);
    }
  }

  /// provider별 소셜 sign-in 서비스에서 토큰을 받아온다(로그인 화면과 동일 패턴 재사용).
  Future<String> _obtainSocialToken(String provider) {
    switch (provider) {
      case 'google':
        return ref.read(googleSignInServiceProvider).obtainIdToken();
      case 'apple':
        return ref.read(appleSignInServiceProvider).obtainIdentityToken();
      case 'kakao':
        return ref.read(kakaoSignInServiceProvider).obtainAccessToken();
      default:
        throw ArgumentError('지원하지 않는 provider: $provider');
    }
  }

  String _providerLabel(BuildContext context, String provider) {
    final l10n = context.l10n;
    return switch (provider) {
      'google' => l10n.providerGoogle,
      'apple' => l10n.providerApple,
      'kakao' => l10n.providerKakao,
      _ => provider,
    };
  }

  /// 로그아웃 — 확인 다이얼로그 후 authProvider.logout() 호출.
  /// logout()이 토큰·WS·세션 캐시를 즉시 정리하므로 라우터가 로그인 화면으로 전환한다.
  Future<void> _confirmLogout() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.profileLogoutConfirmTitle),
        content: Text(l10n.profileLogoutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.profileLogoutTitle),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(authProvider.notifier).logout();
    }
  }

  /// 회원 탈퇴 — 오탈퇴 방지를 위해 **"탈퇴" 글자 입력**을 요구하는 강한 확인 후
  /// `DELETE /api/v1/me`(authProvider.deleteAccount)를 호출한다.
  /// 성공(204) → deleteAccount()가 로그아웃과 동일하게 세션을 정리하므로
  /// 라우터가 로그인 화면으로 전환된다. "탈퇴가 완료되었어요" 안내.
  /// 진행 중에는 스피너를 띄우고 중복 호출을 막는다. 실패 시 안내만.
  Future<void> _confirmDeleteAccount() async {
    if (_deletingAccount) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _DeleteAccountDialog(),
    );
    if (confirmed != true) return;
    if (!mounted) return;

    setState(() => _deletingAccount = true);
    try {
      await ref.read(authProvider.notifier).deleteAccount();
      // 세션이 정리되어 라우터가 로그인 화면으로 보낸 뒤 안내.
      if (mounted) _snack(context.l10n.profileDeleted);
    } catch (e) {
      if (mounted) _snack(context.l10n.profileDeleteFailed);
    } finally {
      if (mounted) setState(() => _deletingAccount = false);
    }
  }

  /// /me 응답에서 이미 연동된 provider 집합을 뽑아낸다(서버가 주면 활용).
  /// 서버가 oauth_providers를 주지 않으면 빈 집합(연동 상태 미표시, 액션 후 안내만).
  Set<String> _linkedProviders(Map<String, dynamic> me) {
    final raw = me['oauth_providers'];
    if (raw is List) {
      return raw.whereType<String>().toSet();
    }
    return const <String>{};
  }

  /// "계정 연동" 섹션: 구글/Apple/카카오 연동 버튼. 미설정 provider는 비활성.
  /// 이미 연동된 provider는 "연동됨"으로 표시(서버가 oauth_providers를 줄 때).
  Widget _buildLinkSection(Set<String> linked) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            context.l10n.profileLinkSectionTitle,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        _linkTile(
          provider: 'google',
          icon: Icons.g_mobiledata,
          configured: ref.watch(googleSignInConfiguredProvider),
          linked: linked.contains('google'),
        ),
        _linkTile(
          provider: 'apple',
          icon: Icons.apple,
          configured: ref.watch(appleSignInConfiguredProvider),
          linked: linked.contains('apple'),
        ),
        _linkTile(
          provider: 'kakao',
          icon: Icons.chat_bubble,
          configured: ref.watch(kakaoSignInConfiguredProvider),
          linked: linked.contains('kakao'),
        ),
      ],
    );
  }

  Widget _linkTile({
    required String provider,
    required IconData icon,
    required bool configured,
    required bool linked,
  }) {
    final l10n = context.l10n;
    final label = _providerLabel(context, provider);
    final busy = _linkingProvider == provider;
    final String subtitle;
    if (!configured) {
      subtitle = l10n.profileLinkPending;
    } else if (linked) {
      subtitle = l10n.profileLinked;
    } else {
      subtitle = l10n.profileLinkSubtitle(label);
    }
    // 미설정·이미 연동됨·(자신 포함) 어떤 연동이든 진행 중이면 비활성.
    final enabled = configured && !linked && _linkingProvider == null;
    final Widget trailing;
    if (busy) {
      trailing = const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (linked) {
      trailing = Icon(Icons.check_circle,
          color: Theme.of(context).colorScheme.primary);
    } else {
      trailing = Text(l10n.profileLinkAction);
    }
    return ListTile(
      leading: Icon(icon),
      title: Text(l10n.profileLinkTitle(label)),
      subtitle: Text(subtitle),
      trailing: trailing,
      enabled: enabled,
      onTap: enabled ? () => _linkSocial(provider) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: me.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
            child: Text(l10n.profileLoadFailed('$e'),
                textAlign: TextAlign.center)),
        data: (d) {
          final nickname = (d['nickname'] as String?) ?? '';
          final allowAllDm = d['allow_all_dm'] == true;
          // 봇 발화 이모지 사용 정도(BL-43). Family 등급 이상만 변경 가능.
          final emojiLevel = d['emoji_level'] as String? ?? 'minimal';
          final plan = d['plan'] as String? ?? 'free';
          const familyOrAbove = {'family', 'clan', 'house', 'enterprise'};
          final emojiUnlocked = familyOrAbove.contains(plan);
          return ListView(
            children: [
              ListTile(
                leading: const Icon(Icons.monitor_heart_outlined),
                title: Text(l10n.profileMonitoringTitle),
                subtitle: Text(l10n.profileMonitoringSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/me/dashboard'),
              ),
              // 운영자에게만 노출 — 비서 템플릿 제작·게시 어드민(BL-16).
              if (ref.watch(isAdminProvider))
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: Text(l10n.profileAdminTemplatesTitle),
                  subtitle: Text(l10n.profileAdminTemplatesSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/admin/templates'),
                ),
              const Divider(),
              SwitchListTile(
                secondary: const Icon(Icons.forum_outlined),
                title: Text(l10n.profileAllowAllDmTitle),
                subtitle: Text(l10n.profileAllowAllDmSubtitle),
                value: allowAllDm,
                onChanged: _setAllowAllDm,
              ),
              const Divider(),
              // 봇 발화 이모지 사용 정도(BL-43) — Family 이상만 변경 가능.
              ListTile(
                leading: const Icon(Icons.emoji_emotions_outlined),
                title: Text(l10n.profileEmojiLevelTitle),
                subtitle: Text(l10n.profileEmojiLevelSubtitle),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'minimal',
                      label: Text(l10n.profileEmojiLevelMinimal),
                    ),
                    ButtonSegment(
                      value: 'balanced',
                      label: Text(l10n.profileEmojiLevelBalanced),
                    ),
                    ButtonSegment(
                      value: 'rich',
                      label: Text(l10n.profileEmojiLevelRich),
                    ),
                  ],
                  selected: {
                    // 잠금 상태에서는 항상 minimal로 표시.
                    emojiUnlocked && {'minimal', 'balanced', 'rich'}.contains(emojiLevel)
                        ? emojiLevel
                        : 'minimal'
                  },
                  // Family 미만이면 비활성(선택 콜백 null).
                  onSelectionChanged: emojiUnlocked
                      ? (sel) => _setEmojiLevel(sel.first)
                      : null,
                ),
              ),
              // 잠금 안내 — Family 미만이면 업그레이드 유도 카드.
              if (!emojiUnlocked)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Card(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    child: ListTile(
                      leading: const Icon(Icons.lock_outline),
                      title: Text(l10n.profileEmojiLevelLocked),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/billing'),
                    ),
                  ),
                ),
              const Divider(),
              Consumer(builder: (context, ref, _) {
                final count = ref.watch(incomingRequestCountProvider);
                final n = count.maybeWhen(data: (v) => v, orElse: () => 0);
                return ListTile(
                  leading: const Icon(Icons.mark_email_unread_outlined),
                  title: Text(l10n.profileDmRequestTitle),
                  subtitle: Text(n > 0
                      ? l10n.profileDmRequestCount(n)
                      : l10n.profileDmRequestManage),
                  trailing: n > 0
                      ? Badge(label: Text('$n'))
                      : const Icon(Icons.chevron_right),
                  onTap: () => context.push('/dm-requests'),
                );
              }),
              ListTile(
                leading: const Icon(Icons.qr_code_2),
                title: Text(l10n.profileQrTitle),
                subtitle: Text(l10n.profileQrSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/qr'),
              ),
              ListTile(
                leading: const Icon(Icons.block),
                title: Text(l10n.profileBlocksTitle),
                subtitle: Text(l10n.profileBlocksSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/blocks'),
              ),
              // 앱 잠금(BL-28/29) — 생체/PIN으로 앱 진입 보호. 기본 OFF.
              Consumer(builder: (context, ref, _) {
                final lock = ref.watch(appLockProvider);
                return ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(l10n.profileAppLockTitle),
                  subtitle: Text(lock.enabled
                      ? l10n.profileAppLockOn
                      : l10n.profileAppLockOff),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/app-lock'),
                );
              }),
              // 첫 진입 온보딩 다시보기(IMP-01).
              ListTile(
                leading: const Icon(Icons.help_outline),
                title: Text(l10n.profileOnboardingTitle),
                subtitle: Text(l10n.profileOnboardingSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showOnboarding(context),
              ),
              // 표시 언어 선택(BL-08) — 시스템 기본/한국어/English/日本語.
              ListTile(
                leading: const Icon(Icons.language),
                title: Text(l10n.profileLanguageTitle),
                subtitle: Text(l10n.profileLanguageSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLanguagePicker(context),
              ),
              const Divider(),
              // 캘린더 — Google 캘린더 연결(유료 게이트는 서버 status.allowed로 판정).
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  l10n.calendarSectionTitle,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
              const GoogleCalendarTile(),
              const Divider(),
              // 약관 — 이용약관·개인정보처리방침 전문(BL-39/IMP-47).
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(l10n.legalTermsTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/legal/terms'),
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: Text(l10n.legalPrivacyTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/legal/privacy'),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.profileLicenseTitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Famulus',
                  applicationVersion: '1.0.0',
                  applicationLegalese: l10n.licenseKrdsAttribution,
                ),
              ),
              const Divider(),
              // 계정 연동 — 로그인한 내 계정에 소셜 계정을 연동(이메일이 달라도).
              _buildLinkSection(_linkedProviders(d)),
              // 위험 영역 — 로그아웃 후 회원 탈퇴. 화면 최하단.
              const Divider(),
              ListTile(
                leading: Icon(Icons.logout,
                    color: Theme.of(context).colorScheme.error),
                title: Text(l10n.profileLogoutTitle,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error)),
                subtitle: Text(l10n.profileLogoutSubtitle(nickname)),
                onTap: _confirmLogout,
              ),
              const Divider(),
              ListTile(
                leading: Icon(Icons.delete_forever,
                    color: Theme.of(context).colorScheme.error),
                title: Text(l10n.profileDeleteAccountTitle,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontWeight: FontWeight.bold)),
                subtitle: Text(l10n.profileDeleteAccountSubtitle),
                trailing: _deletingAccount
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: _deletingAccount ? null : _confirmDeleteAccount,
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 회원 탈퇴 강한 확인 다이얼로그.
/// 영구 삭제·복구 불가 경고를 보여주고, **오탈퇴 방지**로 "탈퇴" 글자를
/// 정확히 입력해야 탈퇴 버튼이 활성화된다. 확정 시 true를 pop한다.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _controller = TextEditingController();
  bool _matched = false;

  /// 사용자가 입력해야 하는 확인 문구(로케일별). didChangeDependencies에서 확정.
  String _confirmWord = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_evaluate);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _confirmWord = context.l10n.profileDeleteConfirmWord;
    _evaluate();
  }

  void _evaluate() {
    final ok = _controller.text.trim() == _confirmWord;
    if (ok != _matched) setState(() => _matched = ok);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = Theme.of(context).colorScheme.error;
    return AlertDialog(
      title: Text(l10n.profileDeleteConfirmTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.profileDeleteConfirmBody),
          const SizedBox(height: 16),
          Text(l10n.profileDeleteConfirmPrompt),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: l10n.profileDeleteConfirmWord,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: error),
          onPressed: _matched ? () => Navigator.pop(context, true) : null,
          child: Text(l10n.profileDeleteConfirmWord),
        ),
      ],
    );
  }
}
