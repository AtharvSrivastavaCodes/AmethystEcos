import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../data/models/ecosystem_device.dart';
import '../widgets/device_card.dart';

/// A radar sweep that shows discovered devices as glowing dots.
class ScanRadar extends StatefulWidget {
  const ScanRadar({
    super.key,
    required this.devices,
    required this.scanning,
    this.animate = true,
  });

  final List<EcosystemDevice> devices;
  final bool scanning;
  final bool animate;

  @override
  State<ScanRadar> createState() => _ScanRadarState();
}

class _ScanRadarState extends State<ScanRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  bool get _shouldAnimate => widget.animate && widget.scanning;

  @override
  void initState() {
    super.initState();
    if (_shouldAnimate) _controller.repeat();
  }

  @override
  void didUpdateWidget(ScanRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!_shouldAnimate && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return CustomPaint(
          painter: _RadarPainter(
            sweep: _controller.value,
            devices: widget.devices,
            scanning: widget.scanning,
          ),
        );
      },
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.sweep,
    required this.devices,
    required this.scanning,
  });

  final double sweep;
  final List<EcosystemDevice> devices;
  final bool scanning;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = math.min(size.width, size.height) * 0.42;

    // Soft amethyst pool under the radar.
    canvas.drawCircle(
      center,
      radius * 1.15,
      Paint()
        ..shader = RadialGradient(
          colors: [
            AmethystColors.amethyst.withValues(alpha: 0.16),
            AmethystColors.amethyst.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius * 1.15)),
    );

    // Concentric rings.
    for (int i = 1; i <= 3; i++) {
      canvas.drawCircle(
        center,
        radius * i / 3,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: i == 3 ? 0.16 : 0.07),
      );
    }

    // Crosshair.
    final Paint axis = Paint()
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.05);
    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      axis,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - radius),
      Offset(center.dx, center.dy + radius),
      axis,
    );

    if (scanning) {
      _paintSweep(canvas, center, radius);
    } else {
      // Idle breathing ring.
      final double pulse = 0.5 + 0.5 * math.sin(sweep * math.pi * 2);
      canvas.drawCircle(
        center,
        radius * (0.55 + 0.25 * pulse),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = AmethystColors.amethyst.withValues(
            alpha: 0.18 * (1 - pulse),
          ),
      );
    }

    _paintDevices(canvas, center, radius);

    // Hub marker.
    canvas.drawCircle(center, 10, Paint()..color = AmethystColors.amethystPale);
    canvas.drawCircle(
      center,
      18,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = AmethystColors.amethyst.withValues(alpha: 0.8),
    );
    canvas.drawCircle(
      center,
      32,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AmethystColors.amethyst.withValues(alpha: 0.18),
    );
  }

  void _paintSweep(Canvas canvas, Offset center, double radius) {
    final double angle = sweep * math.pi * 2;
    final Rect rect = Rect.fromCircle(center: center, radius: radius);
    final Paint sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: angle - math.pi / 2,
        endAngle: angle + math.pi / 2,
        colors: [
          AmethystColors.amethyst.withValues(alpha: 0),
          AmethystColors.amethyst.withValues(alpha: 0.28),
        ],
        stops: const [0.0, 0.5],
        transform: GradientRotation(0),
      ).createShader(rect);
    canvas.drawCircle(center, radius, sweepPaint);

    final Offset edge = Offset(
      center.dx + radius * math.cos(angle),
      center.dy + radius * math.sin(angle),
    );
    canvas.drawLine(
      center,
      edge,
      Paint()
        ..strokeWidth = 2
        ..shader = LinearGradient(
          colors: [
            AmethystColors.amethystPale.withValues(alpha: 0.9),
            AmethystColors.amethyst.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromPoints(center, edge)),
    );
  }

  void _paintDevices(Canvas canvas, Offset center, double radius) {
    final int count = devices.length;
    for (int i = 0; i < count; i++) {
      final double angle = (i / math.max(count, 1)) * math.pi * 2 + 0.5;
      final double distance = radius * (0.35 + 0.5 * ((i * 37 % 11) / 11));
      final Offset point = Offset(
        center.dx + distance * math.cos(angle),
        center.dy + distance * math.sin(angle),
      );
      final Color color = statusColor(devices[i].status);
      final double pulse = 0.5 + 0.5 * math.sin((sweep * math.pi * 2) + i);

      canvas.drawCircle(
        point,
        14 + 6 * pulse,
        Paint()..color = color.withValues(alpha: 0.10 + 0.08 * pulse),
      );
      canvas.drawCircle(point, 4.5, Paint()..color = color);
      canvas.drawLine(
        center,
        point,
        Paint()
          ..strokeWidth = 1
          ..color = AmethystColors.amethyst.withValues(alpha: 0.12),
      );
    }
  }

  @override
  bool shouldRepaint(_RadarPainter oldDelegate) =>
      oldDelegate.sweep != sweep ||
      oldDelegate.scanning != scanning ||
      oldDelegate.devices != devices;
}
