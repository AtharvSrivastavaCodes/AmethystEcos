import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../state/ecosystem_controller.dart';
import '../../onboarding/presentation/onboarding_page.dart';
import '../../shell/presentation/app_shell.dart';
import 'splash_screen.dart';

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
            : controller.needsOnboarding
            ? const OnboardingPage(key: ValueKey('onboarding'))
            : const AppShell(key: ValueKey('shell')),
      ),
    );
  }
}
