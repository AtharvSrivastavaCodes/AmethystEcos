import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';

/// The first screen: the shard forms, the wordmark fades in.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..forward();

  late final Animation<double> _shardScale = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.65, curve: Curves.easeOutBack),
  );

  late final Animation<double> _textFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.4, 1, curve: Curves.easeOutCubic),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.scale(
                  scale: 0.6 + 0.4 * _shardScale.value,
                  child: Opacity(
                    opacity: _controller.value.clamp(0, 1),
                    child: const AmethystShard(size: 132),
                  ),
                ),
                const SizedBox(height: 30),
                Opacity(
                  opacity: _textFade.value,
                  child: Column(
                    children: [
                      Text(
                        AppInfo.name,
                        style: text.headlineLarge?.copyWith(
                          fontSize: 34,
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        AppInfo.tagline,
                        style: text.bodyMedium?.copyWith(
                          color: AmethystColors.textSecondary,
                          letterSpacing: 2.4,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 46),
                SizedBox(
                  width: 120,
                  height: 2,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: Stack(
                      children: [
                        ColoredBox(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                        FractionallySizedBox(
                          widthFactor: Curves.easeInOut.transform(
                            _controller.value,
                          ),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: AmethystColors.accentLine,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
