import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../shell/presentation/app_shell.dart';
import 'splash_screen.dart';

/// Shows the splash, then fades into the app shell.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, this.duration = const Duration(milliseconds: 1700)});

  final Duration duration;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  Timer? _timer;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, () {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AmethystBackdrop(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 600),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: _ready
            ? const AppShell(key: ValueKey('shell'))
            : const SplashScreen(key: ValueKey('splash')),
      ),
    );
  }
}
