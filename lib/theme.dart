import 'package:flutter/material.dart';

import 'widgets/pill_button.dart';

/// 앱의 색과 모양. 영화관 모드처럼 검은 바탕 위에 그리는 곳은 밝은 화면에서도 [Brightness.dark] 를 쓴다.
ThemeData ytdlTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF6743D6),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFBDA9FF) : const Color(0xFF6743D6),
        surface: dark ? const Color(0xFF231E2C) : Colors.white,
        onSurface: dark ? const Color(0xFFF7F2FF) : const Color(0xFF201A2C),
        onSurfaceVariant: dark
            ? const Color(0xFFBDB3CB)
            : const Color(0xFF655D75),
        surfaceContainerLow: dark
            ? const Color(0xFF191620)
            : const Color(0xFFF8F7FB),
        surfaceContainerHighest: dark
            ? const Color(0xFF30283C)
            : const Color(0xFFF1EEF6),
        outlineVariant: dark
            ? const Color(0xFF463D52)
            : const Color(0xFFE7E2EE),
        secondaryContainer: dark
            ? const Color(0xFF392B56)
            : const Color(0xFFF1EBFF),
      );
  // 단추는 모두 PillButton 과 같은 모양(알약 + 그라데이션)이다. TextButton 과 IconButton 은 글자 선택 메뉴,
  // 알림 띠, 영상 조작 막대도 쓰므로 여기서 바꾸지 않고 화면에서 PillButton 을 쓴다.
  const shape = RoundedRectangleBorder(borderRadius: pillRadius);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surfaceContainerLow,
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        backgroundBuilder: pillBackground(
          base: (colors, _) => colors.primary,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        side: BorderSide.none, // 테두리는 바탕과 함께 그린다
        backgroundBuilder: pillBackground(),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
    ),
  );
}
