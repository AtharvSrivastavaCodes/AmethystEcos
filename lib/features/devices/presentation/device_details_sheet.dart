import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem_device.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/signal_bars.dart';
import '../../../shared/widgets/status_chip.dart';
import 'widgets/device_card.dart';

/// Opens the glass detail sheet for a device.
Future<void> showDeviceDetails(
  BuildContext context,
  EcosystemDevice device,
) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    isScrollControlled: true,
    builder: (_) => _DeviceDetailsSheet(device: device),
  );
}

class _DeviceDetailsSheet extends StatelessWidget {
  const _DeviceDetailsSheet({required this.device});

  final EcosystemDevice device;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Color status = statusColor(device.status);

    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GlassPanel(
              blur: 28,
              tint: AmethystColors.surface,
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: AmethystColors.crystal,
                        ),
                        child: Icon(
                          device.platform.icon,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(device.name, style: text.titleLarge),
                            const SizedBox(height: 4),
                            Text(
                              '${device.platform.label} · ${device.osVersion}',
                              style: text.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      StatusChip(
                        label: device.status.label,
                        color: status,
                        pulse: device.status == DeviceStatus.online,
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  _DetailRow(
                    icon: Icons.lan_rounded,
                    label: 'IP address',
                    value: device.ipAddress,
                  ),
                  _DetailRow(
                    icon: Icons.badge_outlined,
                    label: 'Role',
                    value: device.role,
                  ),
                  _DetailRow(
                    icon: Icons.speed_rounded,
                    label: 'Latency',
                    value: device.isHost ? 'local host' : '${device.latencyMs} ms',
                  ),
                  _DetailRow(
                    icon: Icons.wifi_rounded,
                    label: 'Signal',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SignalBars(value: device.signal),
                        const SizedBox(width: 8),
                        Text(
                          '${(device.signal * 100).round()}%',
                          style: text.bodyMedium?.copyWith(
                            color: AmethystColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _DetailRow(
                    icon: Icons.fingerprint_rounded,
                    label: 'Device ID',
                    value: device.id,
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AmethystColors.amethystLight,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.close_rounded, size: 18),
                          label: const Text('Close'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    this.value,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String? value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Icon(icon, size: 17, color: AmethystColors.textMuted),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: text.bodyMedium)),
          if (value != null)
            Text(
              value!,
              style: text.bodyMedium?.copyWith(
                color: AmethystColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ?trailing,
        ],
      ),
    );
  }
}
