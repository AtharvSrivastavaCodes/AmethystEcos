import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';

/// The Amethyst Ecos mark: a faceted amethyst shard with an inner glow.
class AmethystShard extends StatelessWidget {
  const AmethystShard({
    super.key,
    this.size = 96,
    this.glow = true,
    this.sparkles = true,
  });

  final double size;
  final bool glow;
  final bool sparkles;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: AmethystShardPainter(glow: glow, sparkles: sparkles),
      ),
    );
  }
}

/// Paints the shard. Coordinates are normalised so any square size works.
class AmethystShardPainter extends CustomPainter {
  const AmethystShardPainter({this.glow = true, this.sparkles = true});

  final bool glow;
  final bool sparkles;

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.shortestSide;
    Offset p(double x, double y) => Offset(x * size.width, y * size.height);

    // Crystal silhouette: a long shard with a pointed tip.
    final Offset apex = p(0.50, 0.03);
    final Offset shoulderL = p(0.19, 0.27);
    final Offset hipL = p(0.28, 0.70);
    final Offset tip = p(0.50, 0.975);
    final Offset hipR = p(0.72, 0.70);
    final Offset shoulderR = p(0.81, 0.27);

    final Path outline = Path()
      ..moveTo(apex.dx, apex.dy)
      ..lineTo(shoulderL.dx, shoulderL.dy)
      ..lineTo(hipL.dx, hipL.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(hipR.dx, hipR.dy)
      ..lineTo(shoulderR.dx, shoulderR.dy)
      ..close();

    if (glow) {
      canvas.drawPath(
        outline,
        Paint()
          ..color = AmethystColors.amethyst.withValues(alpha: 0.55)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.10),
      );
    }

    canvas.save();
    canvas.clipPath(outline);

    final Rect bounds = Rect.fromLTWH(0, 0, size.width, size.height);

    // Left facet.
    final Path left = Path()
      ..moveTo(apex.dx, apex.dy)
      ..lineTo(shoulderL.dx, shoulderL.dy)
      ..lineTo(hipL.dx, hipL.dy)
      ..lineTo(tip.dx, tip.dy)
      ..close();
    canvas.drawPath(
      left,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AmethystColors.amethystBright, AmethystColors.amethystDeep],
        ).createShader(bounds),
    );

    // Right facet, lighter because the light comes from the right.
    final Path right = Path()
      ..moveTo(apex.dx, apex.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(hipR.dx, hipR.dy)
      ..lineTo(shoulderR.dx, shoulderR.dy)
      ..close();
    canvas.drawPath(
      right,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [AmethystColors.amethystPale, AmethystColors.amethyst],
        ).createShader(bounds),
    );

    // Crown facet on top.
    final Path crown = Path()
      ..moveTo(apex.dx, apex.dy)
      ..lineTo(shoulderL.dx, shoulderL.dy)
      ..lineTo(shoulderR.dx, shoulderR.dy)
      ..close();
    canvas.drawPath(
      crown,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AmethystColors.amethystPale.withValues(alpha: 0.95),
            AmethystColors.amethystLight.withValues(alpha: 0.8),
          ],
        ).createShader(bounds),
    );

    // Inner bloom near the tip.
    canvas.drawCircle(
      p(0.5, 0.66),
      s * 0.30,
      Paint()
        ..shader = RadialGradient(
          colors: [
            AmethystColors.bloom.withValues(alpha: 0.32),
            AmethystColors.bloom.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: p(0.5, 0.66), radius: s * 0.30)),
    );

    // Specular streak across the left facet.
    final Path streak = Path()
      ..moveTo(p(0.27, 0.34).dx, p(0.27, 0.34).dy)
      ..lineTo(p(0.42, 0.22).dx, p(0.42, 0.22).dy)
      ..lineTo(p(0.47, 0.38).dx, p(0.47, 0.38).dy)
      ..lineTo(p(0.33, 0.54).dx, p(0.33, 0.54).dy)
      ..close();
    canvas.drawPath(
      streak,
      Paint()..color = Colors.white.withValues(alpha: 0.14),
    );

    canvas.restore();

    // Crystal edges.
    canvas.drawPath(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, s * 0.012)
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.9),
            AmethystColors.amethystLight.withValues(alpha: 0.55),
            Colors.white.withValues(alpha: 0.2),
          ],
        ).createShader(bounds),
    );

    // Centre ridge from apex to tip.
    canvas.drawLine(
      apex,
      tip,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..strokeWidth = math.max(1, s * 0.008),
    );

    // Girdle lines.
    final Paint girdle = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..strokeWidth = math.max(1, s * 0.008);
    canvas.drawLine(shoulderL, shoulderR, girdle);
    canvas.drawLine(hipL, hipR, girdle);

    if (sparkles) {
      _sparkle(
        canvas,
        p(0.78, 0.15),
        s * 0.075,
        Colors.white.withValues(alpha: 0.9),
      );
      _sparkle(
        canvas,
        p(0.20, 0.55),
        s * 0.05,
        AmethystColors.amethystPale.withValues(alpha: 0.8),
      );
      _sparkle(
        canvas,
        p(0.68, 0.84),
        s * 0.035,
        AmethystColors.glint.withValues(alpha: 0.7),
      );
    }
  }

  void _sparkle(Canvas canvas, Offset center, double radius, Color color) {
    final Path path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - radius)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.18),
    );
  }

  @override
  bool shouldRepaint(AmethystShardPainter oldDelegate) =>
      oldDelegate.glow != glow || oldDelegate.sparkles != sparkles;
}

/// Launcher icon artwork, shared by the app and the icon generator script.
class AppIconPainter extends CustomPainter {
  const AppIconPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final RRect rounded = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.width * 0.22),
    );

    canvas.save();
    canvas.clipRRect(rounded);

    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF241547), Color(0xFF0A0616)],
        ).createShader(rect),
    );

    canvas.drawCircle(
      Offset(size.width * 0.5, size.height * 0.42),
      size.width * 0.52,
      Paint()
        ..shader = RadialGradient(
          colors: [
            AmethystColors.amethyst.withValues(alpha: 0.45),
            AmethystColors.amethystDeep.withValues(alpha: 0.12),
            Colors.transparent,
          ],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );

    final double shardSize = size.width * 0.56;
    canvas.save();
    canvas.translate(
      (size.width - shardSize) / 2,
      (size.height - shardSize) / 2,
    );
    const AmethystShardPainter().paint(canvas, Size.square(shardSize));
    canvas.restore();

    canvas.restore();

    // Crisp outer edge above the artwork.
    canvas.drawRRect(
      rounded.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, size.width * 0.004)
        ..color = Colors.white.withValues(alpha: 0.12),
    );
  }

  @override
  bool shouldRepaint(AppIconPainter oldDelegate) => false;
}
