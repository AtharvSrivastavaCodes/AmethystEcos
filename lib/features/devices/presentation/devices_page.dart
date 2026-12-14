import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem_device.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import 'device_details_sheet.dart';
import 'widgets/device_card.dart';
import 'widgets/scan_radar.dart';

/// The network scanner and the full device list.
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  DeviceStatus? _filter;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<EcosystemDevice> visible = _filter == null
        ? controller.devices
        : controller.devices
              .where((device) => device.status == _filter)
              .toList();

    return PageLayout(
      header: SectionHeader(
        eyebrow: 'Network',
        title: 'Devices',
        subtitle: controller.isScanning
            ? 'Listening for amethyst shards on ${controller.ecosystem.networkName}…'
            : '${controller.devices.length} devices remembered on ${controller.ecosystem.networkName}.',
        trailing: GlowButton(
          label: controller.isScanning ? 'Stop scan' : 'Rescan',
          icon: controller.isScanning ? Icons.stop_rounded : Icons.radar_rounded,
          busy: controller.isScanning,
          onPressed: controller.isScanning ? controller.stopScan : controller.scan,
        ),
      ),
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(18),
          borderRadius: 28,
          tint: AmethystColors.surface,
          child: Column(
            children: [
              SizedBox(
                height: 260,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: ScanRadar(
                        devices: controller.devices,
                        scanning: controller.isScanning,
                        animate: controller.motionEnabled,
                      ),
                    ),
                    Positioned(
                      top: 4,
                      left: 4,
                      child: StatusChip(
                        label: controller.isScanning
                            ? 'Scanning'
                            : controller.devices.isEmpty
                            ? 'Idle'
                            : '${controller.onlineCount} online',
                        color: controller.isScanning
                            ? AmethystColors.glint
                            : AmethystColors.amethystLight,
                        pulse: controller.isScanning,
                      ),
                    ),
                    Positioned(
                      bottom: 4,
                      child: Text(
                        controller.isScanning
                            ? 'Hunting for shards…'
                            : 'Tap Rescan to refresh the mesh',
                        style: text.bodySmall?.copyWith(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Filter', style: text.bodySmall),
            _FilterPill(
              label: 'All',
              selected: _filter == null,
              onTap: () => setState(() => _filter = null),
            ),
            for (final status in DeviceStatus.values)
              _FilterPill(
                label: status.label,
                selected: _filter == status,
                accent: statusColor(status),
                onTap: () => setState(
                  () => _filter = _filter == status ? null : status,
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (visible.isEmpty)
          GlassPanel(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Column(
              children: [
                const Icon(
                  Icons.blur_on_rounded,
                  size: 32,
                  color: AmethystColors.textMuted,
                ),
                const SizedBox(height: 12),
                Text(
                  controller.isScanning
                      ? 'Shards are forming…'
                      : 'No devices match this filter',
                  style: text.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  controller.isScanning
                      ? 'Results appear as each device answers.'
                      : 'Clear the filter or run a new scan.',
                  style: text.bodySmall,
                ),
              ],
            ),
          )
        else
          for (final device in visible)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TweenAnimationBuilder<double>(
                key: ValueKey<String>(device.id),
                tween: Tween<double>(begin: 0, end: 1),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) => Opacity(
                  opacity: value,
                  child: Transform.translate(
                    offset: Offset(0, 12 * (1 - value)),
                    child: child,
                  ),
                ),
                child: DeviceCard(
                  device: device,
                  onTap: () => showDeviceDetails(context, device),
                ),
              ),
            ),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accent = AmethystColors.amethyst,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? accent : AmethystColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
