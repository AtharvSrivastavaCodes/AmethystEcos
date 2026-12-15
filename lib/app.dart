import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/constants/app_info.dart';
import 'core/theme/app_theme.dart';
import 'features/shell/presentation/app_shell.dart';
import 'features/splash/presentation/splash_gate.dart';
import 'state/ecosystem_controller.dart';

/// Root widget: owns the controller, the theme and the launch flow.
class AmethystEcosApp extends StatefulWidget {
  const AmethystEcosApp({
    super.key,
    this.enableSplash = true,
    this.controller,
  });

  /// Set to false in tests to jump straight to the shell.
  final bool enableSplash;

  /// Optional controller, used by tests with a temporary storage directory.
  final EcosystemController? controller;

  @override
  State<AmethystEcosApp> createState() => _AmethystEcosAppState();
}

class _AmethystEcosAppState extends State<AmethystEcosApp> {
  late final EcosystemController _controller =
      widget.controller ?? EcosystemController();
  late final bool _ownsController = widget.controller == null;
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.initialize());
    _lifecycleListener = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  void _onLifecycle(AppLifecycleState state) {
    // Discovery pauses in the background; it restarts when the app is visible.
    unawaited(_controller.setActive(state == AppLifecycleState.resumed));
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return EcosystemScope(
      controller: _controller,
      child: MaterialApp(
        title: AppInfo.name,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: widget.enableSplash ? const SplashGate() : const AppShell(),
      ),
    );
  }
}
