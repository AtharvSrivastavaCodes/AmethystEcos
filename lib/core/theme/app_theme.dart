import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// Builds the single dark theme used across every platform.
abstract final class AppTheme {
  static ThemeData dark() {
    final ColorScheme scheme =
        ColorScheme.fromSeed(
          seedColor: AmethystColors.amethyst,
          brightness: Brightness.dark,
        ).copyWith(
          primary: AmethystColors.amethyst,
          onPrimary: const Color(0xFF140A2B),
          primaryContainer: AmethystColors.amethystDeep,
          onPrimaryContainer: AmethystColors.amethystPale,
          secondary: AmethystColors.bloom,
          onSecondary: const Color(0xFF210A2A),
          surface: AmethystColors.surface,
          onSurface: AmethystColors.textPrimary,
          surfaceContainerHighest: AmethystColors.surfaceHigh,
          outline: const Color(0xFF3A2F5C),
          outlineVariant: const Color(0xFF2A2144),
          error: AmethystColors.danger,
        );

    final ThemeData base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: Colors.transparent,
      splashFactory: InkRipple.splashFactory,
    );

    final TextTheme text = base.textTheme
        .apply(
          bodyColor: AmethystColors.textPrimary,
          displayColor: AmethystColors.textPrimary,
        )
        .copyWith(
          displayLarge: base.textTheme.displayLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -1.6,
          ),
          headlineLarge: base.textTheme.headlineLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -1.0,
          ),
          headlineMedium: base.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(
            color: AmethystColors.textSecondary,
            height: 1.45,
          ),
          bodySmall: base.textTheme.bodySmall?.copyWith(
            color: AmethystColors.textMuted,
            height: 1.4,
          ),
          labelSmall: base.textTheme.labelSmall?.copyWith(
            letterSpacing: 1.4,
            fontWeight: FontWeight.w600,
            color: AmethystColors.textMuted,
          ),
        );

    return base.copyWith(
      textTheme: text,
      iconTheme: const IconThemeData(color: AmethystColors.textSecondary),
      dividerTheme: const DividerThemeData(
        color: Color(0x1AFFFFFF),
        thickness: 1,
        space: 1,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AmethystColors.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x1AFFFFFF)),
        ),
        textStyle: const TextStyle(
          color: AmethystColors.textPrimary,
          fontSize: 12,
        ),
        waitDuration: const Duration(milliseconds: 450),
      ),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: AmethystColors.amethyst,
        selectionColor: Color(0x409B6BFF),
        selectionHandleColor: AmethystColors.amethyst,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? AmethystColors.amethystPale
              : AmethystColors.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? AmethystColors.amethystDeep
              : const Color(0x22FFFFFF);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(const Color(0x339B6BFF)),
        radius: const Radius.circular(8),
        thickness: WidgetStateProperty.all(6),
      ),
    );
  }
}
