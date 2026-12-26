import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../state/ecosystem_controller.dart';
import '../../background/presentation/background_preference_page.dart';

/// First-launch step: the user gives this device its display name.
///
/// The device ID and key pair are already created and stay the same after
/// renaming. No account, e-mail or internet connection is needed.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  late final TextEditingController _name;
  bool _busy = false;
  String? _error;
  int _step = 0;
  String _pendingName = '';

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: EcosystemScope.read(context).deviceName,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_busy) return;
    final String value = _name.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Enter a name for this device.');
      return;
    }
    // Step 2 asks for the background preference on first launch.
    setState(() {
      _pendingName = value;
      _error = null;
      _step = 1;
    });
  }

  Future<void> _completeBackground(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    final bool ok = await EcosystemScope.read(context)
        .completeOnboarding(_pendingName, backgroundMode: enabled);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _step = 0;
        _error = 'Could not save the device name. Try again.';
      });
      return;
    }
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    if (_step == 1) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _step = 0),
                        icon: const Icon(Icons.arrow_back_rounded, size: 16),
                        label: const Text('Back'),
                      ),
                    ),
                    const SizedBox(height: 4),
                    BackgroundPreferenceView(onChoose: _completeBackground),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: GlassPanel(
                padding: const EdgeInsets.fromLTRB(26, 30, 26, 26),
                borderRadius: 28,
                tint: AmethystColors.surface,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: AmethystShard(size: 76)),
                    const SizedBox(height: 20),
                    Text(
                      'Welcome to Amethyst Ecos',
                      textAlign: TextAlign.center,
                      style: text.headlineSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      AppInfo.tagline,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(
                        color: AmethystColors.amethystLight,
                        letterSpacing: 1.2,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Give this device a name. Other Amethyst devices on your '
                      'Wi-Fi will see it when they discover you.',
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(
                        color: AmethystColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _name,
                      autofocus: true,
                      maxLength: 40,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _finish(),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      decoration: InputDecoration(
                        labelText: 'Device name',
                        hintText: 'e.g. My phone',
                        errorText: _error,
                        prefixIcon: const Icon(Icons.badge_outlined),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Device ID ${controller.deviceId.isEmpty ? '—' : controller.deviceId}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                    const SizedBox(height: 18),
                    GlowButton(
                      label: 'Enter Amethyst Ecos',
                      icon: Icons.auto_awesome_rounded,
                      expand: true,
                      busy: _busy,
                      onPressed: _finish,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Everything stays on your local network. No account and '
                      'no internet connection are needed.',
                      textAlign: TextAlign.center,
                      style: text.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
