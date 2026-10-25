import 'package:flutter/material.dart';

/// KRDS(대한민국 정부 표준 디자인 시스템) 토큰을 Flutter ThemeData로.
/// 원칙: 정부 블루 #2563eb는 "행위(action)" 자리에만, 본문 근검정 #1E2124,
/// 영역 분리는 그림자가 아니라 보더+라운드(플랫), Pretendard, 본문 17px/1.5.
class Krds {
  // Primary (Government Blue)
  static const primary = Color(0xFF2563EB); // primary-50 (action)
  static const primaryDeep = Color(0xFF0B50D0); // primary-60 (link text/pressed)
  static const primaryPressed = Color(0xFF083891); // primary-70
  static const primarySubtle = Color(0xFFECF2FE); // primary-5 (info bg)

  // Secondary (Navy)
  static const secondary = Color(0xFF346FB2);
  static const secondarySubtle = Color(0xFFEEF2F7);
  static const secondaryText = Color(0xFF063A74);

  // Gray scale
  static const white = Color(0xFFFFFFFF); // gray-0
  static const surfaceSubtle = Color(0xFFF4F5F6); // gray-5
  static const divider = Color(0xFFE6E8EA); // gray-10
  static const disabledSurface = Color(0xFFCDD1D5); // gray-20
  static const borderSubtle = Color(0xFFB1B8BE); // gray-30
  static const caption = Color(0xFF6D7882); // gray-50
  static const borderStrong = Color(0xFF58616A); // gray-60
  static const textSubtle = Color(0xFF464C53); // gray-70
  static const text = Color(0xFF1E2124); // gray-90 (body/H1)

  // System
  static const danger = Color(0xFFDE3412);
  static const dangerSubtle = Color(0xFFFDEFEC);
  static const warning = Color(0xFFFFB114);
  static const success = Color(0xFF228738);
  static const successSubtle = Color(0xFFEAF6EC);
  static const information = Color(0xFF0B78CB);
  static const informationSubtle = Color(0xFFE7F4FE);
  static const point = Color(0xFFD63D4A); // 정부 적색 (강조 제한)

  // Dark mode
  static const darkBg = Color(0xFF0F1115);
  static const darkFg = Color(0xFFFAFAFA);
  static const darkBorder = Color(0xFF292C32);
  static const darkMuted = Color(0xFF22252A);

  // 채팅 말풍선 전용 토큰 (다른 화면 회귀 0 — 채팅 위젯만 참조).
  // 본문 텍스트(text #1E2124)와 대비 4.5:1 이상 보장(라이트). 사람/봇/나 3종 구분.
  // 내 메시지: 연한 primary 톤(카카오톡식 채움), 사람: 아이보리/크림 웜톤, 봇: 은은한 blue-gray.
  static const chatBubbleMine = Color(0xFFDBE1FF); // 내(보낸) 메시지 — 대비 약 12.4:1
  static const chatBubblePeer = Color(0xFFFBF6E9); // 사람(상대 유저): 아이보리/크림 웜톤 — 본문 #1E2124 대비 13:1 이상
  static const chatBubbleBot = Color(0xFFEAEEF5); // 비서/봇 통일 톤 — 대비 약 13.2:1
  static const chatBubbleBorder = Color(0xFFE5E7EB); // 채움 말풍선 톤 분리용 1px 보더(라이트)
  // 다크 대응(현재 surface 계열과 어울리는 어두운 톤, onSurface darkFg와 대비 확보).
  static const chatBubbleMineDark = Color(0xFF1C3A6E); // 내 메시지(다크) — 흰 텍스트 대비 확보
  static const chatBubblePeerDark = Color(0xFF2A2620); // 사람(다크): 따뜻한 웜그레이/브라운 톤(darkFg 대비 확보)
  static const chatBubbleBotDark = Color(0xFF1E2A3A); // 비서(다크) — 사람과 구분되는 blue-gray

  // Radius scale (KRDS): 버튼/카드/입력 8, 모달 12, pill 1000
  static const rButton = 8.0;
  static const rCard = 8.0;
  static const rInput = 8.0;
  static const rModal = 12.0;

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
    ).copyWith(
      primary: primary,
      onPrimary: white,
      primaryContainer: dark ? primaryPressed : primarySubtle,
      onPrimaryContainer: dark ? primarySubtle : primaryDeep,
      secondary: secondary,
      onSecondary: white,
      secondaryContainer: dark ? const Color(0xFF1C589C) : secondarySubtle,
      onSecondaryContainer: dark ? white : secondaryText,
      tertiary: success,
      onTertiary: white,
      tertiaryContainer: dark ? const Color(0xFF143A1E) : successSubtle,
      onTertiaryContainer: dark ? const Color(0xFFCDEBD3) : const Color(0xFF285D33),
      error: danger,
      onError: white,
      errorContainer: dark ? const Color(0xFF5C1607) : dangerSubtle,
      onErrorContainer: dark ? const Color(0xFFFFD9CE) : const Color(0xFF8A240F),
      surface: dark ? darkBg : white,
      onSurface: dark ? darkFg : text,
      surfaceContainerHighest: dark ? darkMuted : surfaceSubtle,
      surfaceContainerHigh: dark ? darkMuted : surfaceSubtle,
      surfaceContainer: dark ? const Color(0xFF1A1D22) : surfaceSubtle,
      onSurfaceVariant: dark ? borderSubtle : textSubtle,
      outline: dark ? darkBorder : borderStrong,
      outlineVariant: dark ? darkBorder : borderSubtle,
    );

    final onBg = scheme.onSurface;
    TextStyle b(double size, [FontWeight w = FontWeight.w400, Color? c]) =>
        TextStyle(fontSize: size, fontWeight: w, height: 1.5, letterSpacing: 0, color: c ?? onBg);

    final textTheme = TextTheme(
      // Display/Heading (700)
      headlineMedium: b(28, FontWeight.w700),
      headlineSmall: b(24, FontWeight.w700),
      titleLarge: b(22, FontWeight.w700),
      titleMedium: b(19, FontWeight.w700),
      titleSmall: b(17, FontWeight.w700),
      // Body (400) — 17px 기본
      bodyLarge: b(19),
      bodyMedium: b(17),
      bodySmall: b(15, FontWeight.w400, dark ? borderSubtle : textSubtle),
      labelLarge: b(17, FontWeight.w600),
      labelMedium: b(15, FontWeight.w600),
      labelSmall: b(13, FontWeight.w400, caption),
    );

    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(rButton));
    OutlineInputBorder inputBorder(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(rInput),
          borderSide: BorderSide(color: c, width: w),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Pretendard',
      textTheme: textTheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerColor: dark ? darkBorder : divider,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: b(19, FontWeight.w700),
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(rCard),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: white,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: b(17, FontWeight.w600, white),
          shape: buttonShape,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: white,
          elevation: 0,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          textStyle: b(17, FontWeight.w600, white),
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          side: BorderSide(color: scheme.outline),
          textStyle: b(17, FontWeight.w600),
          shape: buttonShape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: dark ? scheme.primary : primaryDeep,
          textStyle: b(17, FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: inputBorder(scheme.outline),
        enabledBorder: inputBorder(scheme.outline),
        focusedBorder: inputBorder(primary, 2),
        errorBorder: inputBorder(danger, 2),
        focusedErrorBorder: inputBorder(danger, 2),
        labelStyle: b(17, FontWeight.w400, scheme.onSurfaceVariant),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: dark ? primaryPressed : primarySubtle,
        elevation: 0,
        height: 64,
        // 처음 온 사용자가 아이콘 뜻을 알 수 있게 라벨을 항상 표시(IMP-24).
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? b(13, FontWeight.w700, dark ? scheme.primary : primaryDeep)
              : b(13, FontWeight.w400, scheme.onSurfaceVariant),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? (dark ? scheme.primary : primaryDeep)
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(rModal)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(rModal)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: text,
        contentTextStyle: b(15, FontWeight.w400, white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(rInput)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          textStyle: WidgetStatePropertyAll(b(15, FontWeight.w600)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(rInput)),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(color: dark ? darkBorder : divider, thickness: 1, space: 1),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(1000)),
      ),
    );
  }
}
