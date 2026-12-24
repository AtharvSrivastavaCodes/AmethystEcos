import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/prompt_dialog.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import '../../splash/presentation/welcome_page.dart';

/// App preferences, local identity and build information.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final String deviceId = controller.deviceId;
    final String shortId = deviceId.length <= 12
        ? deviceId
        : '${deviceId.substring(0, 8)}…${deviceId.substring(deviceId.length - 4)}';

    return PageLayout(
      maxWidth: 900,
      header: const SectionHeader(
        eyebrow: 'Preferences',
        title: 'Settings',
        subtitle: 'How this device appears to others and how the app behaves.',
      ),
      children: [
        GlassPanel(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          borderRadius: 24,
          child: Column(
            children: [
              _SettingsToggle(
                icon: Icons.radar_rounded,
                title: 'Scan on open',
                subtitle:
                    'Look for nearby devices when the Devices tab is shown.',
                value: controller.autoScan,
                onChanged: controller.setAutoScan,
              ),
              const Divider(),
              _SettingsToggle(
                icon: Icons.animation_rounded,
                title: 'Motion and animations',
                subtitle: 'Drifting backdrop, orbit rings and pulses.',
                value: controller.motionEnabled,
                onChanged: controller.setMotionEnabled,
              ),
              const Divider(),
              _SettingsToggle(
                icon: Icons.notifications_active_outlined,
                title: 'Notifications',
                subtitle:
                    'Show an in-app banner for new invitations and messages.',
                value: controller.notificationsEnabled,
                onChanged: controller.setNotificationsEnabled,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GlassPanel(
          padding: const EdgeInsets.all(20),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.fingerprint_rounded,
                    size: 17,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'This device',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 10),
                  StatusChip(
                    label: controller.isScanning ? 'Discovering' : 'Ready',
                    color: controller.isScanning
                        ? AmethystColors.glint
                        : AmethystColors.success,
                    pulse: controller.isScanning,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _InfoRow(
                      label: 'Name',
                      value: controller.deviceName,
                    ),
                  ),
                  TextButton(
                    onPressed: () => _renameDevice(context, controller),
                    child: const Text('Rename'),
                  ),
                ],
              ),
              _InfoRow(
                label: 'Platform',
                value: controller.devicePlatform.label,
              ),
              _InfoRow(
                label: 'System',
                value: controller.identity?.osVersion ?? 'Unknown',
              ),
              _InfoRow(label: 'Identity', value: shortId),
              _InfoRow(
                label: 'Listening port',
                value: controller.listenPort?.toString() ?? 'Not listening',
              ),
              const SizedBox(height: 2),
              Text(
                'Your Ed25519 identity is created once and stored on this device. '
                'Only its public half is shared over the local network; it is '
                'never uploaded anywhere. Changing networks does not change it.',
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GlassPanel(
          padding: const EdgeInsets.all(20),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.lan_rounded,
                    size: 17,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Local network',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: controller.refreshNetwork,
                    child: const Text('Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    (controller.network?.wifi.connected ?? false)
                        ? Icons.wifi_rounded
                        : Icons.wifi_off_rounded,
                    size: 16,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      controller.network?.wifi.label ?? 'Checking Wi-Fi…',
                      style: text.bodySmall?.copyWith(
                        fontSize: 12.5,
                        color: AmethystColors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if ((controller.network?.wifi.needsPermission ?? false) ||
                      (controller.network?.wifi.message?.toLowerCase().contains(
                            'location',
                          ) ??
                          false))
                    TextButton(
                      onPressed: controller.requestWifiAccess,
                      child: const Text('Allow'),
                    ),
                ],
              ),
              if (controller.network?.wifi.message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 4),
                  child: Text(
                    controller.network!.wifi.message!,
                    style: text.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              if ((controller.network?.wifi.interfaceName ?? '').isNotEmpty ||
                  (controller.network?.wifi.signalPercent ?? -1) >= 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    [
                      if ((controller.network?.wifi.interfaceName ?? '')
                          .isNotEmpty)
                        controller.network!.wifi.interfaceName!,
                      if ((controller.network?.wifi.signalPercent ?? -1) >= 0)
                        '${controller.network!.wifi.signalPercent}% signal',
                    ].join(' · '),
                    style: text.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                controller.network?.summary ?? 'Checking interfaces…',
                style: text.bodySmall?.copyWith(
                  fontSize: 12.5,
                  color: AmethystColors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              if (controller.network?.error != null)
                Text(
                  controller.network!.error!,
                  style: text.bodySmall?.copyWith(fontSize: 11.5),
                )
              else
                for (final interface
                    in controller.network?.interfaces ?? const [])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${interface.name} · ${interface.label}',
                      style: text.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  ),
              const SizedBox(height: 4),
              Text(
                'Interface names and addresses come from the operating system. '
                'Wi-Fi state and network name come from the platform network '
                'service. Your identity never depends on the Wi-Fi name.',
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GlassPanel(
          padding: const EdgeInsets.all(22),
          borderRadius: 24,
          child: Column(
            children: [
              Row(
                children: [
                  const AmethystShard(size: 54),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(AppInfo.name, style: text.titleLarge),
                        const SizedBox(height: 4),
                        Text(
                          AppInfo.tagline,
                          style: text.bodyMedium?.copyWith(
                            fontSize: 12.5,
                            color: AmethystColors.amethystLight,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _InfoRow(
                label: 'Version',
                value: '${AppInfo.version} (build ${AppInfo.build})',
              ),
              _InfoRow(label: 'Running on', value: currentPlatform().label),
              _InfoRow(label: 'Packages', value: distributionTargets),
              const SizedBox(height: 6),
              Text(
                AppInfo.philosophy,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Local first: ecosystems, invitations and Amethyst Table history '
                'live on this device. No account, no cloud.',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(fontSize: 11),
              ),
              const SizedBox(height: 14),
              GlowButton(
                label: 'Replay welcome',
                icon: Icons.auto_awesome_rounded,
                variant: GlowButtonVariant.ghost,
                compact: true,
                onPressed: () => _openWelcome(context),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsToggle extends StatelessWidget {
  const _SettingsToggle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: AmethystColors.amethyst.withValues(alpha: 0.16),
            ),
            child: Icon(icon, size: 18, color: AmethystColors.amethystLight),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: text.titleSmall?.copyWith(
                    fontSize: 14,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: text.bodySmall?.copyWith(fontSize: 11.5)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

Future<void> _openWelcome(BuildContext context) {
  final bool animate = EcosystemScope.read(context).motionEnabled;
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext routeContext) => AmethystBackdrop(
        animate: animate,
        child: WelcomePage(
          isReplay: true,
          onComplete: () => Navigator.of(routeContext).maybePop(),
        ),
      ),
    ),
  );
}

Future<void> _renameDevice(
  BuildContext context,
  EcosystemController controller,
) async {
  final String? name = await showPromptDialog(
    context,
    title: 'Rename this device',
    initialValue: controller.deviceName,
    labelText: 'Device name',
    helperText: 'The device ID and keys do not change.',
    maxLength: 40,
  );
  if (name != null) await controller.renameDevice(name);
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: text.bodySmall?.copyWith(fontSize: 12.5)),
          ),
          Expanded(
            child: Text(
              value,
              style: text.bodySmall?.copyWith(
                fontSize: 12.5,
                color: AmethystColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
