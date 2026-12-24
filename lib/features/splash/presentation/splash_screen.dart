import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';

/// The first screen: the shard forms, the wordmark and tagline fade in.
///
/// The tagline rises a few pixels while its letter spacing settles, to match
/// the faceted Amethyst Shard motion. The animation is short and stops on its
/// own, so it stays cheap on every device.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  )..forward();

  late final Animation<double> _shardScale = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.55, curve: Curves.easeOutBack),
  );

  late final Animation<double> _textFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.3, 0.8, curve: Curves.easeOutCubic),
  );

  late final Animation<double> _taglineFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.55, 1, curve: Curves.easeOutCubic),
  );

  late final Animation<Offset> _taglineSlide =
      Tween<Offset>(begin: const Offset(0, 0.45), end: Offset.zero).animate(
        CurvedAnimation(
          parent: _controller,
          curve: const Interval(0.55, 1, curve: Curves.easeOutCubic),
        ),
      );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool animate = !MediaQuery.disableAnimationsOf(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final double taglineValue = animate ? _taglineFade.value : 1.0;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.scale(
                  scale: 0.6 + 0.4 * (animate ? _shardScale.value : 1.0),
                  child: Opacity(
                    opacity: animate ? _controller.value.clamp(0, 1) : 1.0,
                    child: const AmethystShard(size: 132),
                  ),
                ),
                const SizedBox(height: 30),
                Opacity(
                  opacity: animate ? _textFade.value : 1.0,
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
                      const SizedBox(height: 10),
                      SlideTransition(
                        position: animate
                            ? _taglineSlide
                            : const AlwaysStoppedAnimation(Offset.zero),
                        child: Opacity(
                          opacity: taglineValue,
                          child: Text(
                            AppInfo.tagline,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: AmethystColors.amethystLight,
                              letterSpacing: 1.8,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 40),
                SizedBox(
                  width: 140,
                  height: 2,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: Stack(
                      children: [
                        ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
                        FractionallySizedBox(
                          widthFactor: animate
                              ? Curves.easeInOut.transform(_controller.value)
                              : 1.0,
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
