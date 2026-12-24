import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../state/ecosystem_controller.dart';

/// The opening welcome experience: the Amethyst identity, tagline and
/// philosophy revealed in a short, calm sequence.
///
/// It is shown once on first launch before onboarding, and can be opened
/// again from Settings. With reduced motion enabled all text is visible at
/// once and nothing moves.
class WelcomePage extends StatefulWidget {
  const WelcomePage({
    super.key,
    required this.onComplete,
    this.isReplay = false,
  });

  /// Called when the user continues or skips (or closes a replay).
  final VoidCallback onComplete;

  /// True when opened again from Settings rather than on first launch.
  final bool isReplay;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5200),
  );

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final bool reduceMotion =
        !EcosystemScope.of(context).motionEnabled ||
        MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations;
    if (reduceMotion) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _progress(double begin, double end) {
    final double value = ((_controller.value - begin) / (end - begin)).clamp(
      0.0,
      1.0,
    );
    return Curves.easeOutCubic.transform(value);
  }

  Widget _appear(double value, Widget child) {
    return Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 16 * (1 - value)),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 48, 20, 28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        final double head = _progress(0.0, 0.22);
                        final double tagline = _progress(0.12, 0.34);
                        final double rule = _progress(0.24, 0.42);
                        final double button = _progress(0.80, 0.94);

                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Opacity(
                              opacity: head,
                              child: Transform.scale(
                                scale: 0.86 + 0.14 * head,
                                child: const AmethystShard(size: 88),
                              ),
                            ),
                            const SizedBox(height: 22),
                            _appear(
                              head,
                              ShaderMask(
                                shaderCallback: (Rect bounds) =>
                                    const LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        AmethystColors.amethystPale,
                                        AmethystColors.amethystLight,
                                        AmethystColors.amethyst,
                                      ],
                                    ).createShader(bounds),
                                child: Text(
                                  AppInfo.welcomeTitle,
                                  textAlign: TextAlign.center,
                                  style: text.headlineLarge?.copyWith(
                                    fontSize: 36,
                                    height: 1.05,
                                    letterSpacing: 8,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            _appear(
                              tagline,
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(99),
                                  color: AmethystColors.amethyst.withValues(
                                    alpha: 0.10,
                                  ),
                                  border: Border.all(
                                    color: AmethystColors.amethystLight
                                        .withValues(alpha: 0.22),
                                  ),
                                ),
                                child: Text(
                                  AppInfo.tagline,
                                  textAlign: TextAlign.center,
                                  style: text.bodyMedium?.copyWith(
                                    color: AmethystColors.amethystPale,
                                    fontSize: 13,
                                    letterSpacing: 1.2,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            Container(
                              width: 180 * rule,
                              height: 1.5,
                              decoration: const BoxDecoration(
                                gradient: AmethystColors.accentLine,
                              ),
                            ),
                            const SizedBox(height: 26),
                            for (
                              int i = 0;
                              i < AppInfo.welcomeParagraphs.length;
                              i++
                            ) ...[
                              _appear(
                                _progress(0.26 + i * 0.12, 0.42 + i * 0.12),
                                Text(
                                  AppInfo.welcomeParagraphs[i],
                                  textAlign: TextAlign.center,
                                  style: _paragraphStyle(text, i),
                                ),
                              ),
                              if (i != AppInfo.welcomeParagraphs.length - 1)
                                const SizedBox(height: 14),
                            ],
                            const SizedBox(height: 30),
                            _appear(
                              button,
                              GlowButton(
                                label: widget.isReplay ? 'Close' : 'Continue',
                                icon: widget.isReplay
                                    ? Icons.check_rounded
                                    : Icons.auto_awesome_rounded,
                                onPressed: widget.onComplete,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 8,
              child: TextButton(
                onPressed: widget.onComplete,
                child: Text(widget.isReplay ? 'Close' : 'Skip'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  TextStyle? _paragraphStyle(TextTheme text, int index) {
    if (index == 2) {
      return text.bodyMedium?.copyWith(
        fontSize: 14.5,
        height: 1.5,
        fontWeight: FontWeight.w600,
        color: AmethystColors.amethystLight,
      );
    }
    if (index == 3) {
      return text.bodyMedium?.copyWith(
        fontSize: 16.5,
        height: 1.4,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
        color: AmethystColors.amethystPale,
      );
    }
    return text.bodyMedium?.copyWith(
      fontSize: 14,
      height: 1.55,
      color: AmethystColors.textSecondary,
    );
  }
}
