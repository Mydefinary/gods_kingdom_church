import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/i18n/locale_controller.dart';

/// 첫 진입 온보딩(IMP-01).
///
/// 최초 1회만(SharedPreferences `onboarding_seen_v1`) 가벼운 인트로 카드를
/// 보여주고, 핵심 사용법 3가지를 안내한다:
///   ① 사람과의 채팅과 비서와의 채팅이 '비서' 탭으로 분리돼 있다는 점
///   ② 비서에게 무엇을 시킬 수 있는지(기록·요약·일정 등)
///   ③ 비서 마켓에서 새 비서를 추가할 수 있다는 점(IMP-26)
///
/// 다시보기는 [showOnboarding]을 직접 호출하면 된다(설정 등에서 연결 가능).
const onboardingSeenKey = 'onboarding_seen_v1';

/// 최초 1회만 온보딩을 노출한다. 이미 본 적이 있으면 아무 것도 하지 않는다.
/// 셸(RootNav)에서 첫 프레임 이후 호출한다.
Future<void> maybeShowOnboarding(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(onboardingSeenKey) == true) return;
  if (!context.mounted) return;
  await showOnboarding(context);
  await prefs.setBool(onboardingSeenKey, true);
}

/// 온보딩 인트로 카드를 띄운다(플래그와 무관 — 다시보기용으로도 사용).
Future<void> showOnboarding(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const _OnboardingDialog(),
  );
}

class _OnboardingPage {
  const _OnboardingPage({
    required this.icon,
    required this.title,
    required this.body,
  });
  final IconData icon;
  final String title;
  final String body;
}

/// 페이지 아이콘은 로케일 무관(const). title/body는 build 시점에 l10n으로 해석.
const _pageIcons = <IconData>[
  Icons.smart_toy_outlined,
  Icons.checklist_rtl_outlined,
  Icons.storefront_outlined,
];

List<_OnboardingPage> _buildPages(BuildContext context) {
  final l10n = context.l10n;
  return [
    _OnboardingPage(
      icon: _pageIcons[0],
      title: l10n.onboardingTitle1,
      body: l10n.onboardingBody1,
    ),
    _OnboardingPage(
      icon: _pageIcons[1],
      title: l10n.onboardingTitle2,
      body: l10n.onboardingBody2,
    ),
    _OnboardingPage(
      icon: _pageIcons[2],
      title: l10n.onboardingTitle3,
      body: l10n.onboardingBody3,
    ),
  ];
}

class _OnboardingDialog extends StatefulWidget {
  const _OnboardingDialog();

  @override
  State<_OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<_OnboardingDialog> {
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _isLast => _index == _pageIcons.length - 1;

  void _next() {
    if (_isLast) {
      Navigator.of(context).pop();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  /// "비서 추가하러 가기" — 온보딩을 닫고 비서 마켓으로 이동(IMP-26 동선과 연결).
  /// 팝 이후 이 위젯의 context는 비활성화되므로 라우터를 미리 잡아 사용한다.
  void _goMarket() {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.go('/assistants/market');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pages = _buildPages(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 260,
                child: PageView.builder(
                  controller: _controller,
                  itemCount: pages.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (context, i) {
                    final p = pages[i];
                    // 작은 화면·큰 글자에서도 넘치지 않도록 스크롤 가능하게 감싼다.
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircleAvatar(
                            radius: 36,
                            backgroundColor: scheme.primaryContainer,
                            child: Icon(p.icon,
                                size: 36, color: scheme.onPrimaryContainer),
                          ),
                          const SizedBox(height: 20),
                          Text(p.title,
                              style: Theme.of(context).textTheme.titleLarge,
                              textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          Text(p.body,
                              style: Theme.of(context).textTheme.bodyMedium,
                              textAlign: TextAlign.center),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < pages.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _index ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: i == _index
                            ? scheme.primary
                            : scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(context.l10n.onboardingSkip),
                  ),
                  const Spacer(),
                  // 마지막 장에서는 비서 마켓으로 바로 진입하는 보조 동선 제공.
                  if (_isLast)
                    TextButton(
                      onPressed: _goMarket,
                      child: Text(context.l10n.onboardingAddAssistant),
                    ),
                  FilledButton(
                    onPressed: _next,
                    child: Text(_isLast
                        ? context.l10n.onboardingStart
                        : context.l10n.onboardingNext),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
