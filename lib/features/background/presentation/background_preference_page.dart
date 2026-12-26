import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../state/ecosystem_controller.dart';

/// Shared content for the first-launch background preference.
///
/// Used as the second onboarding step and as a one-time page for existing
/// users after an upgrade. The choice is saved persistently and the same
/// preference can be changed later in Settings.
class BackgroundPreferenceView extends StatefulWidget {
  const BackgroundPreferenceView({super.key, required this.onChoose});

  /// Called with `true` for **Enable Background Mode** and `false` for
  /// **Not Now**.
  final Future<void> Function(bool enabled) onChoose;

  @override
  State<BackgroundPreferenceView> createState() =>
      _BackgroundPreferenceViewState();
}

class _BackgroundPreferenceViewState extends State<BackgroundPreferenceView> {
  bool _busy = false;

  Future<void> _choose(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onChoose(enabled);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final AppPlatform platform = currentPlatform();
    final bool android = platform == AppPlatform.android;
    final bool desktop =
        platform == AppPlatform.linux ||
        platform == AppPlatform.windows ||
        platform == AppPlatform.macos;

    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(26, 30, 26, 26),
      borderRadius: 28,
      tint: AmethystColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: AmethystShard(size: 72)),
          const SizedBox(height: 18),
          Text(
            'Keep Amethyst Ecos Connected',
            textAlign: TextAlign.center,
            style: text.headlineSmall,
          ),
          const SizedBox(height: 10),
          Text(
            'Stay connected to your ecosystem, receive messages and '
            'invitations, and keep important activities running even when the '
            'application window is closed.',
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(
              color: AmethystColors.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 22),
          _ChoiceExplanation(
            icon: Icons.notifications_active_rounded,
            title: 'Enable Background Mode',
            lines: android
                ? const [
                    'Amethyst Ecos keeps its local network connection active '
                        'while you use other apps.',
                    'A small ongoing notification shows that background mode '
                        'is active.',
                    'Allow notifications so you can see messages, invitations '
                        'and file events.',
                  ]
                : const [
                    'Amethyst Ecos starts automatically when you sign in to '
                        'this computer.',
                    'Closing the window hides it instead of stopping it. It '
                        'keeps receiving messages, invitations and file events.',
                    'Reopen it from the system tray at any time.',
                  ],
          ),
          const SizedBox(height: 12),
          _ChoiceExplanation(
            icon: Icons.pause_circle_outline_rounded,
            title: 'Not Now',
            lines: android
                ? const [
                    'Amethyst Ecos is not started automatically by any system '
                        'feature.',
                    'When you open it manually, it keeps processing events '
                        'while Android allows it.',
                    'Android can stop background work to save battery.',
                  ]
                : const [
                    'Amethyst Ecos does not start automatically when you sign '
                        'in or restart this computer.',
                    'When you open it manually, closing the window still keeps '
                        'it running in the background until you choose Exit.',
                    'You can change this choice later in Settings.',
                  ],
          ),
          if (desktop) ...[
            const SizedBox(height: 12),
            Text(
              'On desktop, the choice above only controls automatic startup. '
              'A manually opened Amethyst Ecos always keeps running after its '
              'window is closed until you exit it from the tray.',
              textAlign: TextAlign.center,
              style: text.bodySmall?.copyWith(fontSize: 11.5),
            ),
          ],
          const SizedBox(height: 22),
          GlowButton(
            label: 'Enable Background Mode',
            icon: Icons.bolt_rounded,
            expand: true,
            busy: _busy,
            onPressed: () => _choose(true),
          ),
          const SizedBox(height: 10),
          GlowButton(
            label: 'Not Now',
            icon: Icons.schedule_rounded,
            variant: GlowButtonVariant.ghost,
            expand: true,
            onPressed: _busy ? null : () => _choose(false),
          ),
        ],
      ),
    );
  }
}

class _ChoiceExplanation extends StatelessWidget {
  const _ChoiceExplanation({
    required this.icon,
    required this.title,
    required this.lines,
  });

  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: AmethystColors.amethyst.withValues(alpha: 0.08),
        border: Border.all(
          color: AmethystColors.amethystLight.withValues(alpha: 0.18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AmethystColors.amethystLight),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: text.titleSmall?.copyWith(
                    fontSize: 13.5,
                    color: AmethystColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final String line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '• $line',
                style: text.bodySmall?.copyWith(
                  fontSize: 11.8,
                  height: 1.4,
                  color: AmethystColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One-time page for existing users whose stored settings have no background
/// preference yet. New users choose inside onboarding.
class BackgroundPreferencePage extends StatelessWidget {
  const BackgroundPreferencePage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = EcosystemScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: BackgroundPreferenceView(
                onChoose: controller.completeBackgroundPreference,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
