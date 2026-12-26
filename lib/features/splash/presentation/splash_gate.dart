import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../state/ecosystem_controller.dart';
import '../../background/presentation/background_preference_page.dart';
import '../../onboarding/presentation/onboarding_page.dart';
import '../../shell/presentation/app_shell.dart';
import 'splash_screen.dart';
import 'welcome_page.dart';

/// Shows the splash while the identity, storage and network come up, then
/// fades into the app shell.
class SplashGate extends StatefulWidget {
  const SplashGate({
    super.key,
    this.minimumDuration = const Duration(milliseconds: 1400),
  });

  final Duration minimumDuration;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  Timer? _timer;
  bool _minimumElapsed = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.minimumDuration, () {
      if (mounted) setState(() => _minimumElapsed = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final bool ready = _minimumElapsed && controller.ready;

    return AmethystBackdrop(
      animate: controller.motionEnabled,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 600),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: !ready
            ? const SplashScreen(key: ValueKey('splash'))
            : controller.error != null
            ? _StartupErrorView(
                key: const ValueKey('startup-error'),
                message: controller.error!,
                onRetry: controller.retryInitialize,
              )
            : controller.needsWelcome
            ? WelcomePage(
                key: const ValueKey('welcome'),
                onComplete: controller.completeWelcome,
              )
            : controller.needsOnboarding
            ? const OnboardingPage(key: ValueKey('onboarding'))
            : controller.needsBackgroundChoice
            ? const BackgroundPreferencePage(key: ValueKey('background'))
            : const AppShell(key: ValueKey('shell')),
      ),
    );
  }
}

/// Shown when startup cannot finish, for example when the operating system
/// keyring is not running. Nothing is written in plain text; the user gets a
/// clear reason and can retry after fixing the environment.
class _StartupErrorView extends StatelessWidget {
  const _StartupErrorView({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: GlassPanel(
              padding: const EdgeInsets.fromLTRB(26, 28, 26, 24),
              borderRadius: 26,
              tint: AmethystColors.surface,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Amethyst Ecos could not start',
                    textAlign: TextAlign.center,
                    style: text.headlineSmall,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    message,
                    style: text.bodyMedium?.copyWith(
                      color: AmethystColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 22),
                  GlowButton(
                    label: 'Try again',
                    icon: Icons.refresh_rounded,
                    expand: true,
                    onPressed: () => onRetry(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
