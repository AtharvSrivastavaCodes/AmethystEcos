import 'package:material_ui/material_ui.dart';

/// The complete colour palette of AmethystEcos.
///
/// Colours are taken from a Minecraft amethyst shard: a deep violet body with
/// light lavender highlights, a magenta "bloom" from amethyst clusters and a
/// faint cyan glint on the crystal edges.
abstract final class AmethystColors {
  // Base layers, from the darkest void to raised glass panels.
  static const Color voidBlack = Color(0xFF06040D);
  static const Color background = Color(0xFF0A0716);
  static const Color surface = Color(0xFF151027);
  static const Color surfaceHigh = Color(0xFF1E1735);
  static const Color surfaceSoft = Color(0xFF241B3D);

  // Crystal body.
  static const Color amethystDeep = Color(0xFF4A2792);
  static const Color amethyst = Color(0xFF9B6BFF);
  static const Color amethystBright = Color(0xFFB98BFF);
  static const Color amethystLight = Color(0xFFD4BDFF);
  static const Color amethystPale = Color(0xFFF0E6FF);

  // Highlight accents.
  static const Color bloom = Color(0xFFE47BFF);
  static const Color glint = Color(0xFF7FE7F5);

  // Text.
  static const Color textPrimary = Color(0xFFF4EEFF);
  static const Color textSecondary = Color(0xFFB0A4CC);
  static const Color textMuted = Color(0xFF746A94);

  // Semantic.
  static const Color success = Color(0xFF6EE7B7);
  static const Color warning = Color(0xFFFFC978);
  static const Color danger = Color(0xFFFF7B93);

  static const LinearGradient crystal = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [amethystBright, amethystDeep],
  );

  static const LinearGradient bloomGlow = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFC9A7FF), Color(0xFF7C4DFF)],
  );

  static const LinearGradient accentLine = LinearGradient(
    colors: [
      Color(0x00E47BFF),
      Color(0xFF9B6BFF),
      Color(0xFFE47BFF),
      Color(0x00E47BFF),
    ],
  );
}
