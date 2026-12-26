import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/app_info.dart';
import 'core/theme/app_theme.dart';
import 'features/shell/presentation/app_shell.dart';
import 'features/splash/presentation/splash_gate.dart';
import 'state/ecosystem_controller.dart';

/// Observes route changes so a table page is only "visible" while its route is
/// on top. Dialogs and pushed pages cover it without making it invisible to
/// the navigator (UI-001).
final RouteObserver<ModalRoute<void>> amethystRouteObserver =
    RouteObserver<ModalRoute<void>>();

/// Root widget: owns the controller, the theme and the launch flow.
class AmethystApp extends StatefulWidget {
  const AmethystApp({super.key, this.enableSplash = true, this.controller});

  /// Set to false in tests to jump straight to the shell.
  final bool enableSplash;

  /// Optional controller, used by tests with a temporary storage directory.
  final EcosystemController? controller;

  @override
  State<AmethystApp> createState() => _AmethystAppState();
}

class _AmethystAppState extends State<AmethystApp> {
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
    // Only a resumed app is focused. On desktop `inactive` means another
    // window has focus, so messages must still notify and stay unread.
    final bool active = state == AppLifecycleState.resumed;
    unawaited(_controller.setActive(active));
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
        navigatorObservers: [amethystRouteObserver],
        builder: (context, child) => ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.light,
              systemNavigationBarDividerColor: Colors.transparent,
            ),
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: !_controller.motionEnabled),
              child: child!,
            ),
          ),
        ),
        home: widget.enableSplash ? const SplashGate() : const AppShell(),
      ),
    );
  }
}
