import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// The animated deep-violet backdrop that every screen sits on.
///
/// The motion is a continuous, seamless water-like flow: slow drifting light
/// blooms, layered caustic bands and a faint crystal grid. Every layer is a
/// function of a periodic phase, so the loop has no start, end or reset.
/// Set [animate] to false to freeze it (used by the reduce-motion setting).
/// Rendering also pauses when the widget is hidden (TickerMode is off).
class AmethystBackdrop extends StatefulWidget {
  const AmethystBackdrop({super.key, required this.child, this.animate = true});

  final Widget child;
  final bool animate;

  @override
  State<AmethystBackdrop> createState() => _AmethystBackdropState();
}

class _AmethystBackdropState extends State<AmethystBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 48),
  );

  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickerEnabled) return;
    _tickerEnabled = enabled;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(AmethystBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final bool shouldRun = widget.animate && _tickerEnabled;
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldRun && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AmethystColors.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => CustomPaint(
                isComplex: true,
                painter: _BackdropPainter(progress: _controller.value),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    // One full phase per loop. All terms use integer multiples of `t`, so the
    // wrap from 1 to 0 is invisible.
    final double t = progress * math.pi * 2;
    final Rect rect = Offset.zero & size;

    // Base vertical wash.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0D0820), Color(0xFF07040F)],
        ).createShader(rect),
    );

    // Drifting light blooms, like light seen through moving water.
    _bloom(
      canvas,
      center: Offset(
        size.width * (0.18 + 0.06 * math.sin(t)),
        size.height * (0.12 + 0.05 * math.cos(t)),
      ),
      radius: size.shortestSide * 0.72,
      color: AmethystColors.amethystDeep.withValues(alpha: 0.55),
    );
    _bloom(
      canvas,
      center: Offset(
        size.width * (0.86 + 0.05 * math.cos(t)),
        size.height * (0.32 + 0.07 * math.sin(t)),
      ),
      radius: size.shortestSide * 0.6,
      color: AmethystColors.bloom.withValues(alpha: 0.20),
    );
    _bloom(
      canvas,
      center: Offset(
        size.width * (0.62 + 0.07 * math.sin(t)),
        size.height * (0.92 + 0.04 * math.cos(t)),
      ),
      radius: size.shortestSide * 0.8,
      color: AmethystColors.amethyst.withValues(alpha: 0.18),
    );

    // Two flowing caustic bands. Each band is layered sine curves with
    // different frequencies and slow phases, so the motion never repeats
    // abruptly within the loop.
    _causticBand(
      canvas,
      size,
      baseline: 0.32,
      amplitude: size.height * 0.12,
      t: t,
      phase: 0.0,
      color: AmethystColors.amethyst.withValues(alpha: 0.055),
    );
    _causticBand(
      canvas,
      size,
      baseline: 0.68,
      amplitude: size.height * 0.10,
      t: t,
      phase: 2.1,
      color: AmethystColors.amethystLight.withValues(alpha: 0.035),
    );

    _grid(canvas, size);
  }

  void _bloom(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
  }) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
          stops: const [0, 1],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  /// Draws one soft horizontal band whose edges ripple like water.
  void _causticBand(
    Canvas canvas,
    Size size, {
    required double baseline,
    required double amplitude,
    required double t,
    required double phase,
    required Color color,
  }) {
    const int steps = 32;
    final Path path = Path();
    for (int i = 0; i <= steps; i++) {
      final double x = size.width * i / steps;
      final double u = i / steps * math.pi * 2;
      final double y =
          size.height * baseline +
          math.sin(u * 1.0 + t + phase) * amplitude * 0.55 +
          math.sin(u * 2.0 - t * 2 + phase * 0.7) * amplitude * 0.25 +
          math.sin(u * 3.0 + t * 3 + phase * 1.3) * amplitude * 0.12;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
  }

  void _grid(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = const Color(0x0CFFFFFF)
      ..strokeWidth = 1;
    const double step = 64;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
