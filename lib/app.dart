import 'package:material_ui/material_ui.dart';

import 'core/constants/app_info.dart';
import 'core/theme/app_theme.dart';
import 'features/shell/presentation/app_shell.dart';
import 'features/splash/presentation/splash_gate.dart';
import 'state/ecosystem_controller.dart';

/// Root widget: owns the controller, the theme and the launch flow.
class AmethystEcosApp extends StatefulWidget {
  const AmethystEcosApp({super.key, this.enableSplash = true});

  /// Set to false in tests to jump straight to the shell.
  final bool enableSplash;

  @override
  State<AmethystEcosApp> createState() => _AmethystEcosAppState();
}

class _AmethystEcosAppState extends State<AmethystEcosApp> {
  late final EcosystemController _controller = EcosystemController();

  @override
  void dispose() {
    _controller.dispose();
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
