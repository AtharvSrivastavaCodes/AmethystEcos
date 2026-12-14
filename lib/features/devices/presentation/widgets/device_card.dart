import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../data/models/ecosystem_device.dart';
import '../../../../shared/widgets/glass_panel.dart';
import '../../../../shared/widgets/signal_bars.dart';
import '../../../../shared/widgets/status_chip.dart';

Color statusColor(DeviceStatus status) => switch (status) {
  DeviceStatus.online => AmethystColors.success,
  DeviceStatus.idle => AmethystColors.warning,
  DeviceStatus.offline => AmethystColors.textMuted,
};

/// One tappable row in the device list.
///
/// Wide cards show the status on the right; narrow cards move it below the
/// name so nothing overflows on a phone.
class DeviceCard extends StatelessWidget {
  const DeviceCard({
    super.key,
    required this.device,
    this.onTap,
    this.compact = false,
  });

  final EcosystemDevice device;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final Color status = statusColor(device.status);
    final TextTheme text = Theme.of(context).textTheme;
    final String address = device.isHost
        ? device.ipAddress
        : '${device.ipAddress}  ·  ${device.latencyMs} ms';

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
                '${device.osVersion} · ${device.role}',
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
            label: device.status.label,
            color: status,
            pulse: device.status == DeviceStatus.online,
          );

          final Widget chevron = onTap == null
              ? const SizedBox.shrink()
              : const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: AmethystColors.textMuted,
                  ),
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
                    chevron,
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SignalBars(value: device.signal),
                    const SizedBox(width: 8),
                    statusChip,
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: text.bodySmall?.copyWith(
                          fontSize: 11,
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
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: identity),
                    if (device.isHost) ...[
                      const SizedBox(width: 8),
                      const StatusChip(
                        label: 'Host',
                        color: AmethystColors.amethystLight,
                        icon: Icons.workspace_premium_rounded,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SignalBars(value: device.signal),
                        const SizedBox(width: 8),
                        Flexible(child: statusChip),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        fontSize: 11,
                        color: AmethystColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              chevron,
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
