import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../data/models/ecosystem_device.dart';
import '../../../../shared/widgets/glass_panel.dart';
import '../../../../shared/widgets/status_chip.dart';

Color statusColor(DeviceStatus status) => switch (status) {
  DeviceStatus.online => AmethystColors.success,
  DeviceStatus.idle => AmethystColors.warning,
  DeviceStatus.offline => AmethystColors.textMuted,
};

/// "Seen just now" style label for a peer, without exposing its address.
String lastSeenLabel(EcosystemDevice device) {
  if (device.isSelf) return 'This device';
  final Duration age = DateTime.now().difference(device.lastSeen);
  if (age.inSeconds < 60) return 'Seen just now';
  if (age.inMinutes < 60) return 'Seen ${age.inMinutes}m ago';
  if (age.inHours < 24) return 'Seen ${age.inHours}h ago';
  return 'Seen ${age.inDays}d ago';
}

/// One tappable row in the device list.
///
/// Wide cards show the status on the right; narrow cards move it below the
/// name so nothing overflows on a phone.
class DeviceCard extends StatelessWidget {
  const DeviceCard({
    super.key,
    required this.device,
    this.onTap,
    this.onInvite,
    this.compact = false,
  });

  final EcosystemDevice device;
  final VoidCallback? onTap;
  final VoidCallback? onInvite;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final Color status = statusColor(device.status);
    final TextTheme text = Theme.of(context).textTheme;
    final String detail = '${device.platform.label} · ${lastSeenLabel(device)}';

    return GlassPanel(
      onTap: onTap,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 18,
        vertical: compact ? 12 : 16,
      ),
      borderRadius: 18,
      glowColor: AmethystColors.amethyst,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool narrow = constraints.maxWidth < 420;

          final Widget identity = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                device.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleMedium?.copyWith(
                  fontSize: compact ? 14 : 15,
                  color: device.status == DeviceStatus.offline
                      ? AmethystColors.textSecondary
                      : AmethystColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(
                  color: AmethystColors.textMuted,
                  fontSize: 12,
                ),
              ),
            ],
          );

          final Widget statusChip = StatusChip(
            label: device.isSelf ? 'You' : device.status.label,
            color: device.isSelf ? AmethystColors.amethystLight : status,
            pulse: device.status == DeviceStatus.online && !device.isSelf,
          );

          final Widget actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onInvite != null)
                IconButton(
                  tooltip: 'Invite to an ecosystem',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.group_add_outlined,
                    size: 18,
                    color: AmethystColors.amethystLight,
                  ),
                  onPressed: onInvite,
                ),
              if (onTap != null)
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: AmethystColors.textMuted,
                ),
            ],
          );

          final Widget badge = _PlatformBadge(device: device);

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    badge,
                    const SizedBox(width: 12),
                    Expanded(child: identity),
                    actions,
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    statusChip,
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        device.osVersion.isEmpty
                            ? device.platform.label
                            : device.osVersion,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: text.bodySmall?.copyWith(
                          fontSize: 10.5,
                          color: AmethystColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          }

          return Row(
            children: [
              badge,
              const SizedBox(width: 14),
              Expanded(child: identity),
              const SizedBox(width: 12),
              statusChip,
              const SizedBox(width: 6),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _PlatformBadge extends StatelessWidget {
  const _PlatformBadge({required this.device});

  final EcosystemDevice device;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AmethystColors.amethyst.withValues(alpha: 0.30),
            AmethystColors.amethystDeep.withValues(alpha: 0.16),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Icon(
        device.platform.icon,
        size: 20,
        color: AmethystColors.amethystLight,
      ),
    );
  }
}
