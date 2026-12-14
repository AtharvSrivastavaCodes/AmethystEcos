import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';

/// App preferences, ecosystem details and build information.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return PageLayout(
      maxWidth: 900,
      header: const SectionHeader(
        eyebrow: 'Preferences',
        title: 'Settings',
        subtitle: 'Tune how the ecosystem scans, animates and shares.',
      ),
      children: [
        GlassPanel(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          borderRadius: 24,
          child: Column(
            children: [
              _SettingsToggle(
                icon: Icons.radar_rounded,
                title: 'Auto-scan on launch',
                subtitle: 'Look for new shards every time the app opens.',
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
                title: 'Device notifications',
                subtitle: 'Tell me when a shard joins or leaves the mesh.',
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
                  const Icon(Icons.hub_rounded, size: 17, color: AmethystColors.amethystLight),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Ecosystem',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: StatusChip(
                      label: '${controller.devices.length} devices',
                      color: AmethystColors.amethystLight,
                      icon: Icons.diamond_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _InfoRow(label: 'Name', value: controller.ecosystem.name),
              _InfoRow(label: 'Network', value: controller.ecosystem.networkName),
              _InfoRow(label: 'Subnet', value: controller.ecosystem.subnet),
              _InfoRow(label: 'Passphrase', value: controller.ecosystem.passphrase),
              _InfoRow(
                label: 'Host',
                value: '${controller.host?.name ?? '—'} (${currentPlatform().label})',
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
                        const SizedBox(height: 2),
                        Text(
                          AppInfo.taglineLong,
                          style: text.bodySmall?.copyWith(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _InfoRow(label: 'Version', value: '${AppInfo.version} (build ${AppInfo.build})'),
              _InfoRow(label: 'Running on', value: currentPlatform().label),
              _InfoRow(label: 'Packages', value: distributionTargets),
              const SizedBox(height: 6),
              Text(
                'Built with Flutter · dark glass design',
                style: text.bodySmall?.copyWith(fontSize: 11),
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
