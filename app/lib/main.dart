import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kakao_flutter_sdk_user/kakao_flutter_sdk_user.dart';

import 'app/responsive_frame.dart';
import 'app/router.dart';
import 'core/config.dart';
import 'core/auth/app_lock_controller.dart';
import 'core/auth/auth_controller.dart';
import 'core/i18n/locale_controller.dart';
import 'core/theme/krds_theme.dart';
import 'core/share/share_intent.dart';
import 'core/notifications/local_notifications.dart';
import 'features/auth/app_lock_screen.dart';
import 'features/chat/chat_providers.dart';
import 'l10n/app_localizations.dart';

void main() {
  // 플러그인(로컬 알림 등) 초기화를 위해 바인딩 보장. runApp 이전 1회.
  WidgetsFlutterBinding.ensureInitialized();
  // 웹: 해시(#) 없는 깔끔한 path URL. 새로고침·뒤로가기 시 현재 경로 유지.
  usePathUrlStrategy();
  // intl 날짜 로케일 심볼 초기화(모든 로케일) — DateFormat(ko/en/ja) 사용처 대비.
  initializeDateFormatting();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/licenses/Pretendard-OFL.txt');
    yield LicenseEntryWithLineBreaks(['Pretendard'], license);
  });
  // 카카오 SDK 초기화 — 키가 주입된 경우에만(미설정 시 카카오 버튼은 비활성/안내).
  if (AppConfig.kakaoSignInConfigured) {
    KakaoSdk.init(
      nativeAppKey: AppConfig.kakaoNativeAppKey.isNotEmpty
          ? AppConfig.kakaoNativeAppKey
          : null,
      javaScriptAppKey:
          AppConfig.kakaoJsKey.isNotEmpty ? AppConfig.kakaoJsKey : null,
    );
  }
  runApp(const ProviderScope(child: SebastianApp()));
}

class SebastianApp extends ConsumerStatefulWidget {
  const SebastianApp({super.key});

  @override
  ConsumerState<SebastianApp> createState() => _SebastianAppState();
}

class _SebastianAppState extends ConsumerState<SebastianApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 로컬 알림 초기화(웹은 no-op). 수신 메시지 알림(IMP-52)에 사용.
    if (!kIsWeb) {
      ref.read(localNotificationsProvider).init();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 백그라운드/비활성 진입 — 앱 잠금 grace 측정 시작(BL-28).
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      ref.read(appLockProvider.notifier).onBackground();
    }
    // 포그라운드 복귀 시: 앱 잠금 평가(grace 초과 시 잠금) + WS 재연결 + 대화 새로고침.
    if (state == AppLifecycleState.resumed) {
      ref.read(appLockProvider.notifier).onForeground();
      if (ref.read(authProvider).loggedIn) {
        ref.read(wsClientProvider).reconnect();
        ref.read(conversationsProvider.notifier).refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 로그인되면 모바일 공유 시트 수신 시작 (웹/데스크톱은 no-op)
    ref.listen(authProvider, (prev, next) {
      if (next.loggedIn) ref.read(shareIntentProvider).start();
    });

    final router = ref.watch(routerProvider);
    // 사용자가 고른 언어(null이면 기기 로케일 → ko 폴백). BL-08.
    final locale = ref.watch(localeProvider);

    return MaterialApp.router(
      // 표시 제목은 로케일 적용 전에도 쓰이므로 기본 브랜드명 유지(ko 폴백과 동일).
      onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: Krds.light(),
      darkTheme: Krds.dark(),
      routerConfig: router,
      // 앱 잠금 게이트(BL-28): 잠금 시 라우터 콘텐츠 위를 덮어 콘텐츠 비표시.
      builder: (context, child) => ResponsiveFrame(
        child: AppLockGate(child: child ?? const SizedBox.shrink()),
      ),
    );
  }
}
