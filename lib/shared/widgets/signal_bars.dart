import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// Four bars that show signal quality, like a Wi-Fi indicator.
class SignalBars extends StatelessWidget {
  const SignalBars({super.key, required this.value, this.color});

  /// Signal quality from 0 to 1.
  final double value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color active = color ??
        (value > 0.66
            ? AmethystColors.success
            : value > 0.4
            ? AmethystColors.warning
            : AmethystColors.danger);
    const int bars = 4;
    final int lit = (value.clamp(0, 1) * bars).ceil();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List<Widget>.generate(bars, (index) {
        final bool on = index < lit && value > 0.05;
        return Padding(
          padding: EdgeInsets.only(left: index == 0 ? 0 : 3),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            width: 3,
            height: 5 + index * 3.5,
            decoration: BoxDecoration(
              color: on
                  ? active.withValues(alpha: 0.9)
                  : Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        );
      }),
    );
  }
}

/// A labelled progress bar used for network health.
class HealthBar extends StatelessWidget {
  const HealthBar({super.key, required this.value, this.label});

  final double value;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                '${(value * 100).round()}%',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AmethystColors.amethystLight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            height: 6,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: value.clamp(0, 1)),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (context, animated, _) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: animated,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: AmethystColors.bloomGlow,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
