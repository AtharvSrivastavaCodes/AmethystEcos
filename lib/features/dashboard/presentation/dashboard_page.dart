import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/signal_bars.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import '../../devices/presentation/device_details_sheet.dart';
import '../../devices/presentation/widgets/device_card.dart';

/// First screen: live snapshot of the ecosystem.
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, this.onOpenDevices, this.onOpenEcosystem});

  final VoidCallback? onOpenDevices;
  final VoidCallback? onOpenEcosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final bool scanning = controller.isScanning;

    return PageLayout(
      header: SectionHeader(
        eyebrow: 'Local ecosystem',
        title: _greeting(),
        subtitle: 'Your shard network is open. ${controller.onlineCount} devices are connected.',
        trailing: GlowButton(
          label: scanning ? 'Scanning…' : 'Scan network',
          icon: Icons.radar_rounded,
          busy: scanning,
          onPressed: scanning ? null : controller.scan,
        ),
      ),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final bool wide = constraints.maxWidth >= 980;
            final Widget hero = _HeroCard(controller: controller);
            final Widget side = Column(
              children: [
                _PulseCard(controller: controller),
                const SizedBox(height: 16),
                _ActionsCard(
                  controller: controller,
                  onOpenDevices: onOpenDevices,
                  onOpenEcosystem: onOpenEcosystem,
                ),
              ],
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: hero),
                  const SizedBox(width: 18),
                  Expanded(flex: 4, child: side),
                ],
              );
            }
            return Column(
              children: [hero, const SizedBox(height: 16), side],
            );
          },
        ),
        const SizedBox(height: 18),
        _StatGrid(controller: controller),
        const SizedBox(height: 30),
        Row(
          children: [
            Flexible(
              child: Text(
                'Devices on this network',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleLarge,
              ),
            ),
            const SizedBox(width: 12),
            const Spacer(),
            GlowButton(
              label: 'View all',
              icon: Icons.arrow_forward_rounded,
              variant: GlowButtonVariant.ghost,
              compact: true,
              onPressed: onOpenDevices,
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (controller.devices.isEmpty)
          const _EmptyDevices()
        else
          for (final device in controller.devices.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _Reveal(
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

String _greeting() {
  final int hour = DateTime.now().hour;
  if (hour < 12) return 'Good morning';
  if (hour < 18) return 'Good afternoon';
  return 'Good evening';
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.controller});

  final EcosystemController controller;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;

    return GlassPanel(
      padding: const EdgeInsets.all(24),
      borderRadius: 28,
      tint: AmethystColors.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool compact = constraints.maxWidth < 520;
          final Widget details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const StatusChip(
                label: 'Ecosystem online',
                color: AmethystColors.success,
                pulse: true,
              ),
              const SizedBox(height: 16),
              Text(
                controller.ecosystem.name,
                style: text.headlineMedium?.copyWith(fontSize: compact ? 26 : 32),
              ),
              const SizedBox(height: 6),
              Text(
                'Hosted on ${controller.host?.name ?? 'this device'} · ${controller.ecosystem.subnet}',
                style: text.bodyMedium,
              ),
              const SizedBox(height: 20),
              const GlowDivider(margin: EdgeInsets.only(bottom: 18)),
              Row(
                children: [
                  _Metric(
                    label: 'Shards',
                    value: '${controller.onlineCount}',
                    caption: 'online',
                  ),
                  _Metric(
                    label: 'Platforms',
                    value: '${controller.platformCount}',
                    caption: 'kinds',
                  ),
                  _Metric(
                    label: 'Health',
                    value: '${(controller.ecosystem.health * 100).round()}%',
                    caption: 'stable',
                  ),
                ],
              ),
            ],
          );

          final Widget core = _CrystalCore(
            controller: controller,
            size: compact ? 150 : 186,
          );

          if (compact) {
            return Column(
              children: [details, const SizedBox(height: 18), core],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: details),
              const SizedBox(width: 12),
              core,
            ],
          );
        },
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.caption});

  final String label;
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(label),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(
                value,
                maxLines: 1,
                style: text.headlineMedium?.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  caption,
                  maxLines: 1,
                  style: text.bodySmall?.copyWith(fontSize: 11),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The rotating shard with the device platform chips around it.
class _CrystalCore extends StatefulWidget {
  const _CrystalCore({required this.controller, required this.size});

  final EcosystemController controller;
  final double size;

  @override
  State<_CrystalCore> createState() => _CrystalCoreState();
}

class _CrystalCoreState extends State<_CrystalCore>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 22),
  );

  @override
  void initState() {
    super.initState();
    if (widget.controller.motionEnabled) _controller.repeat();
  }

  @override
  void didUpdateWidget(_CrystalCore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller.motionEnabled && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.controller.motionEnabled && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double size = widget.size;
    final List<AppPlatform> platforms = widget.controller.devices
        .map((device) => device.platform)
        .toSet()
        .take(3)
        .toList();

    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => Transform.rotate(
              angle: _controller.value * math.pi * 2,
              child: CustomPaint(
                size: Size.square(size),
                painter: _OrbitPainter(),
              ),
            ),
          ),
          AmethystShard(size: size * 0.52),
          for (int i = 0; i < platforms.length; i++)
            Align(
              alignment: Alignment(
                math.cos(-math.pi / 2 + i * 2 * math.pi / platforms.length),
                math.sin(-math.pi / 2 + i * 2 * math.pi / platforms.length),
              ),
              child: _PlatformChip(platform: platforms[i]),
            ),
        ],
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = size.width * 0.42;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.10),
    );

    // Dashed orbit.
    final Paint dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = AmethystColors.amethyst.withValues(alpha: 0.55);
    const int segments = 28;
    for (int i = 0; i < segments; i += 2) {
      final double start = i / segments * math.pi * 2;
      final double sweep = math.pi * 2 / segments;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius * 0.82),
        start,
        sweep,
        false,
        dash,
      );
    }

    // Two bright nodes on the orbit.
    final Paint node = Paint()
      ..color = AmethystColors.amethystPale
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawCircle(Offset(center.dx, center.dy - radius), 3, node);
    canvas.drawCircle(
      Offset(center.dx + radius * 0.82, center.dy),
      2.4,
      node,
    );
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) => false;
}

class _PlatformChip extends StatelessWidget {
  const _PlatformChip({required this.platform});

  final AppPlatform platform;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        color: AmethystColors.surfaceHigh.withValues(alpha: 0.9),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: AmethystColors.amethyst.withValues(alpha: 0.22),
            blurRadius: 14,
          ),
        ],
      ),
      child: Icon(
        platform.icon,
        size: 16,
        color: AmethystColors.amethystLight,
      ),
    );
  }
}

class _PulseCard extends StatelessWidget {
  const _PulseCard({required this.controller});

  final EcosystemController controller;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final Duration uptime = controller.ecosystem.uptime;

    return GlassPanel(
      padding: const EdgeInsets.all(20),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.monitor_heart_outlined, size: 18, color: AmethystColors.amethystLight),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Ecosystem pulse',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium,
                ),
              ),
              const SizedBox(width: 8),
              const StatusChip(
                label: 'Live',
                color: AmethystColors.glint,
                pulse: true,
              ),
            ],
          ),
          const SizedBox(height: 18),
          HealthBar(
            label: 'Network health',
            value: controller.ecosystem.health,
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _MiniStat(
                  icon: Icons.speed_rounded,
                  label: 'Latency',
                  value: '${controller.ecosystem.latencyMs} ms',
                ),
              ),
              Container(
                width: 1,
                height: 30,
                color: Colors.white.withValues(alpha: 0.08),
              ),
              Expanded(
                child: _MiniStat(
                  icon: Icons.timer_outlined,
                  label: 'Uptime',
                  value: '${uptime.inHours}h ${uptime.inMinutes % 60}m',
                  alignEnd: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.icon,
    required this.label,
    required this.value,
    this.alignEnd = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Row(
      mainAxisAlignment:
          alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AmethystColors.textMuted),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment:
                alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(fontSize: 11),
              ),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleMedium?.copyWith(
                  fontSize: 14,
                  color: AmethystColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionsCard extends StatelessWidget {
  const _ActionsCard({
    required this.controller,
    this.onOpenDevices,
    this.onOpenEcosystem,
  });

  final EcosystemController controller;
  final VoidCallback? onOpenDevices;
  final VoidCallback? onOpenEcosystem;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.all(14),
      borderRadius: 24,
      child: Column(
        children: [
          _ActionTile(
            icon: Icons.radar_rounded,
            title: 'Scan the network',
            subtitle: 'Find new shards on your Wi-Fi',
            busy: controller.isScanning,
            onTap: controller.isScanning ? null : controller.scan,
          ),
          const SizedBox(height: 8),
          _ActionTile(
            icon: Icons.hub_rounded,
            title: 'Open ecosystem map',
            subtitle: 'See how the shards link',
            onTap: onOpenEcosystem,
          ),
          const SizedBox(height: 8),
          _ActionTile(
            icon: Icons.devices_other_rounded,
            title: 'Manage devices',
            subtitle: '${controller.devices.length} devices known',
            onTap: onOpenDevices,
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatefulWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool busy;

  @override
  State<_ActionTile> createState() => _ActionTileState();
}

class _ActionTileState extends State<_ActionTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool enabled = widget.onTap != null;

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: _hovered && enabled
                ? AmethystColors.amethyst.withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.03),
            border: Border.all(
              color: Colors.white.withValues(alpha: _hovered && enabled ? 0.16 : 0.06),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: AmethystColors.amethyst.withValues(alpha: 0.18),
                ),
                child: widget.busy
                    ? const Padding(
                        padding: EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: AmethystColors.amethystLight,
                        ),
                      )
                    : Icon(widget.icon, size: 16, color: AmethystColors.amethystLight),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: text.titleSmall?.copyWith(
                        fontSize: 13,
                        color: AmethystColors.textPrimary,
                      ),
                    ),
                    Text(
                      widget.subtitle,
                      style: text.bodySmall?.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: _hovered ? AmethystColors.amethystLight : AmethystColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.controller});

  final EcosystemController controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final int columns = constraints.maxWidth >= 860
            ? 3
            : constraints.maxWidth >= 520
            ? 2
            : 1;
        const double gap = 14;
        final double width =
            (constraints.maxWidth - gap * (columns - 1)) / columns;

        final List<Widget> cards = [
          _StatCard(
            icon: Icons.diamond_outlined,
            label: 'Shards',
            value: '${controller.devices.length}',
            caption: '${controller.onlineCount} online',
          ),
          _StatCard(
            icon: Icons.layers_outlined,
            label: 'Platforms',
            value: '${controller.platformCount}',
            caption: 'Windows · Linux · Android',
          ),
          _StatCard(
            icon: Icons.wifi_rounded,
            label: 'Avg signal',
            value: '${(controller.averageSignal * 100).round()}%',
            caption: 'across the mesh',
            trailing: SignalBars(value: controller.averageSignal),
          ),
        ];

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final card in cards) SizedBox(width: width, child: card),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: AmethystColors.amethystLight),
              const SizedBox(width: 8),
              MicroLabel(label),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: text.headlineMedium?.copyWith(fontSize: 26),
          ),
          const SizedBox(height: 2),
          Text(caption, style: text.bodySmall?.copyWith(fontSize: 11.5)),
        ],
      ),
    );
  }
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices();

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 22),
      child: Column(
        children: [
          const Icon(Icons.blur_on_rounded, size: 30, color: AmethystColors.textMuted),
          const SizedBox(height: 10),
          Text(
            'No shards discovered yet',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Run a scan to find the devices on your Wi-Fi.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Small entrance animation used for list rows.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - value)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
