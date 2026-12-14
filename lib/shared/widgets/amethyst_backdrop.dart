import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// The animated deep-violet backdrop that every screen sits on.
///
/// Three slow drifting light blooms, a faint crystal grid and a vignette give
/// the glass panels something to refract. Set [animate] to false to freeze it
/// (used by the reduce-motion setting).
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
    duration: const Duration(seconds: 24),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.repeat();
  }

  @override
  void didUpdateWidget(AmethystBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.animate && _controller.isAnimating) {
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

    _bloom(
      canvas,
      center: Offset(
        size.width * (0.18 + 0.05 * math.sin(t)),
        size.height * (0.12 + 0.04 * math.cos(t * 0.8)),
      ),
      radius: size.shortestSide * 0.72,
      color: AmethystColors.amethystDeep.withValues(alpha: 0.55),
    );
    _bloom(
      canvas,
      center: Offset(
        size.width * (0.86 + 0.04 * math.cos(t * 0.7)),
        size.height * (0.32 + 0.06 * math.sin(t * 0.9)),
      ),
      radius: size.shortestSide * 0.6,
      color: AmethystColors.bloom.withValues(alpha: 0.20),
    );
    _bloom(
      canvas,
      center: Offset(
        size.width * (0.62 + 0.06 * math.sin(t * 0.5)),
        size.height * (0.92 + 0.03 * math.cos(t * 0.6)),
      ),
      radius: size.shortestSide * 0.8,
      color: AmethystColors.amethyst.withValues(alpha: 0.18),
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
