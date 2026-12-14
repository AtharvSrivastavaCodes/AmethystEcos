import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem_device.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../state/ecosystem_controller.dart';
import '../../devices/presentation/device_details_sheet.dart';
import '../../devices/presentation/widgets/device_card.dart';

/// A constellation view of the ecosystem: the host shard in the centre and
/// every device linked to it.
class EcosystemMapPage extends StatefulWidget {
  const EcosystemMapPage({super.key});

  @override
  State<EcosystemMapPage> createState() => _EcosystemMapPageState();
}

class _EcosystemMapPageState extends State<EcosystemMapPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  @override
  void initState() {
    super.initState();
    _controller.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool motion = EcosystemScope.of(context).motionEnabled;
    if (!motion && _controller.isAnimating) {
      _controller.stop();
    } else if (motion && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return PageLayout(
      header: SectionHeader(
        eyebrow: 'Constellation',
        title: 'Ecosystem',
        subtitle:
            'The host shard shares its light with ${controller.devices.length} devices.',
      ),
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(16),
          borderRadius: 28,
          tint: AmethystColors.surface,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final double height = constraints.maxWidth < 640 ? 430 : 520;
              return SizedBox(
                height: height,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    return _MapCanvas(
                      devices: controller.devices,
                      progress: _controller.value,
                      onDeviceTap: (device) =>
                          showDeviceDetails(context, device),
                    );
                  },
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            final bool wide = constraints.maxWidth >= 780;
            final Widget legend = GlassPanel(
              padding: const EdgeInsets.all(18),
              borderRadius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Legend', style: text.titleMedium),
                  const SizedBox(height: 14),
                  const _LegendRow(
                    color: AmethystColors.amethystLight,
                    label: 'Host shard',
                  ),
                  const _LegendRow(
                    color: AmethystColors.success,
                    label: 'Online device',
                  ),
                  const _LegendRow(
                    color: AmethystColors.warning,
                    label: 'Idle device',
                  ),
                  const _LegendRow(
                    color: AmethystColors.textMuted,
                    label: 'Offline device',
                  ),
                ],
              ),
            );

            final Widget info = GlassPanel(
              padding: const EdgeInsets.all(18),
              borderRadius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Mesh details', style: text.titleMedium),
                  const SizedBox(height: 14),
                  _InfoRow(label: 'Network', value: controller.ecosystem.networkName),
                  _InfoRow(label: 'Subnet', value: controller.ecosystem.subnet),
                  _InfoRow(label: 'Host', value: controller.host?.name ?? '—'),
                  _InfoRow(
                    label: 'Platforms',
                    value: controller.devices
                        .map((device) => device.platform.label)
                        .toSet()
                        .join(', '),
                  ),
                ],
              ),
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: legend),
                  const SizedBox(width: 16),
                  Expanded(flex: 2, child: info),
                ],
              );
            }
            return Column(
              children: [legend, const SizedBox(height: 16), info],
            );
          },
        ),
      ],
    );
  }
}

class _MapCanvas extends StatelessWidget {
  const _MapCanvas({
    required this.devices,
    required this.progress,
    required this.onDeviceTap,
  });

  final List<EcosystemDevice> devices;
  final double progress;
  final ValueChanged<EcosystemDevice> onDeviceTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final Offset center = Offset(
          constraints.maxWidth / 2,
          constraints.maxHeight / 2,
        );
        final double radius = math.min(
          constraints.maxWidth * 0.36,
          constraints.maxHeight * 0.36,
        );
        final int count = devices.length;
        final Offset hostPoint = center + Offset(0, -radius * 0.18);
        final List<Offset> points = [
          for (int i = 0; i < count; i++)
            Offset(
              center.dx +
                  math.cos(-math.pi / 2 + i * 2 * math.pi / math.max(count, 1)) *
                      radius,
              center.dy +
                  math.sin(-math.pi / 2 + i * 2 * math.pi / math.max(count, 1)) *
                      radius,
            ),
        ];

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _LinkPainter(
                  host: hostPoint,
                  nodes: points,
                  devices: devices,
                  progress: progress,
                ),
              ),
            ),
            // Host node.
            Positioned(
              left: hostPoint.dx - 46,
              top: hostPoint.dy - 60,
              child: _HostNode(
                name: devices.isEmpty ? 'No host' : 'Amethyst host',
                subtitle: devices.isEmpty
                    ? 'scan to begin'
                    : '${devices.length} linked',
                animate: progress,
              ),
            ),
            for (int i = 0; i < count; i++)
              Positioned(
                left: points[i].dx - 38,
                top: points[i].dy - 38,
                child: _DeviceNode(
                  device: devices[i],
                  onTap: () => onDeviceTap(devices[i]),
                  progress: progress,
                  index: i,
                ),
              ),
            if (count == 0)
              const Center(
                child: Padding(
                  padding: EdgeInsets.only(top: 180),
                  child: Text(
                    'Run a scan to grow the constellation.',
                    style: TextStyle(color: AmethystColors.textMuted, fontSize: 12),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _LinkPainter extends CustomPainter {
  _LinkPainter({
    required this.host,
    required this.nodes,
    required this.devices,
    required this.progress,
  });

  final Offset host;
  final List<Offset> nodes;
  final List<EcosystemDevice> devices;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    // Ambient rings.
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = math.min(size.width * 0.36, size.height * 0.36);
    for (int i = 1; i <= 3; i++) {
      canvas.drawCircle(
        center,
        radius * i / 3.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: 0.045),
      );
    }

    for (int i = 0; i < nodes.length; i++) {
      final EcosystemDevice device = devices[i];
      final Color color = statusColor(device.status);
      final bool online = device.status != DeviceStatus.offline;

      canvas.drawLine(
        host,
        nodes[i],
        Paint()
          ..strokeWidth = 1
          ..color = AmethystColors.amethyst.withValues(alpha: 0.14),
      );

      if (online) {
        // A light pulse travelling to the host.
        final double t = (progress + i * 0.17) % 1;
        final Offset pulse = Offset.lerp(nodes[i], host, t)!;
        canvas.drawCircle(
          pulse,
          3.2,
          Paint()
            ..color = color.withValues(alpha: 0.9)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_LinkPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.nodes.length != nodes.length;
}

class _HostNode extends StatelessWidget {
  const _HostNode({
    required this.name,
    required this.subtitle,
    required this.animate,
  });

  final String name;
  final String subtitle;
  final double animate;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return SizedBox(
      width: 92,
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AmethystColors.surfaceHigh.withValues(alpha: 0.9),
              border: Border.all(
                color: AmethystColors.amethyst.withValues(alpha: 0.55),
              ),
              boxShadow: [
                BoxShadow(
                  color: AmethystColors.amethyst.withValues(alpha: 0.35),
                  blurRadius: 30,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: const Center(child: AmethystShard(size: 46)),
          ),
          const SizedBox(height: 8),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(
              fontSize: 11,
              color: AmethystColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(fontSize: 9.5),
          ),
        ],
      ),
    );
  }
}

class _DeviceNode extends StatefulWidget {
  const _DeviceNode({
    required this.device,
    required this.onTap,
    required this.progress,
    required this.index,
  });

  final EcosystemDevice device;
  final VoidCallback onTap;
  final double progress;
  final int index;

  @override
  State<_DeviceNode> createState() => _DeviceNodeState();
}

class _DeviceNodeState extends State<_DeviceNode> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final Color color = statusColor(widget.device.status);
    final TextTheme text = Theme.of(context).textTheme;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: 76,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: _hovered ? 62 : 56,
                height: _hovered ? 62 : 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AmethystColors.surface.withValues(alpha: 0.92),
                  border: Border.all(
                    color: color.withValues(alpha: _hovered ? 0.9 : 0.5),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: _hovered ? 0.35 : 0.16),
                      blurRadius: _hovered ? 26 : 16,
                    ),
                  ],
                ),
                child: Icon(
                  widget.device.platform.icon,
                  size: _hovered ? 24 : 21,
                  color: color,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                widget.device.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: AmethystColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                widget.device.status.label,
                style: TextStyle(fontSize: 9, color: color.withValues(alpha: 0.85)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 8),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12),
          ),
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
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label, style: text.bodySmall?.copyWith(fontSize: 12)),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              style: text.bodySmall?.copyWith(
                fontSize: 12,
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
