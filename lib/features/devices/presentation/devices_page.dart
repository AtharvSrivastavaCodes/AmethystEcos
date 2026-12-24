import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem.dart';
import '../../../data/models/ecosystem_device.dart';
import '../../../data/models/invitation.dart';
import '../../../data/net/network_info.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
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
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) EcosystemScope.read(context).scanOnOpen();
    });
  }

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
            ? 'Looking for Amethyst Ecos devices on this Wi-Fi…'
            : '${controller.onlineCount} of ${controller.devices.length} '
                  '${controller.devices.length == 1 ? 'device' : 'devices'} online '
                  'on this network.',
        trailing: GlowButton(
          label: controller.isScanning ? 'Stop scan' : 'Rescan',
          icon: controller.isScanning
              ? Icons.stop_rounded
              : Icons.radar_rounded,
          onPressed: controller.isScanning
              ? controller.stopScan
              : controller.scan,
        ),
      ),
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(18),
          borderRadius: 28,
          tint: AmethystColors.surface,
          child: SizedBox(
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
                        : controller.devices.length <= 1
                        ? 'Waiting'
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
                        ? 'Hunting for nearby devices…'
                        : 'Discovery runs only while the app is open',
                    style: text.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                controller.network?.summary ?? 'Checking local network…',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ),
            if (controller.network?.wifi.needsPermission ?? false) ...[
              const SizedBox(width: 4),
              TextButton(
                onPressed: controller.requestWifiAccess,
                child: const Text('Allow Wi-Fi'),
              ),
            ],
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () => _connectManually(context, controller),
              icon: const Icon(Icons.link_rounded, size: 17),
              label: const Text('Connect by address'),
            ),
          ],
        ),
        const SizedBox(height: 10),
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
                onTap: () =>
                    setState(() => _filter = _filter == status ? null : status),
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
                  onTap: device.isSelf
                      ? null
                      : () => showDeviceActionsSheet(context, device),
                  onInvite: device.isSelf
                      ? null
                      : () => showInviteSheet(context, device),
                ),
              ),
            ),
        const SizedBox(height: 8),
        Text(
          'Devices are discovered on the local network only. Pairing is never '
          'implied by Wi-Fi: joining an ecosystem always needs an accepted '
          'invitation.',
          style: text.bodySmall?.copyWith(fontSize: 11.5),
        ),
      ],
    );
  }
}

Future<void> _connectManually(
  BuildContext context,
  EcosystemController controller,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ConnectDialog(controller: controller),
  );
}

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog({required this.controller});

  final EcosystemController controller;

  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog> {
  final TextEditingController _field = TextEditingController();
  String? _error;
  bool _connecting = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_connecting) return;
    final ({String host, int port})? endpoint =
        NetworkInfoService.parseEndpoint(_field.text);
    if (endpoint == null) {
      setState(() => _error = 'Enter an address like 192.168.1.24:45123');
      return;
    }
    setState(() {
      _error = null;
      _connecting = true;
    });
    final bool started = await widget.controller.connectToEndpoint(
      endpoint.host,
      endpoint.port,
    );
    if (!mounted) return;
    if (!started) {
      setState(() {
        _connecting = false;
        _error = 'Could not start the connection. Check the address.';
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Connect by address'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Use this when broadcast discovery is blocked by the network. '
            'Enter the address and listening port shown in Settings on the '
            'other device, for example 192.168.1.24:45123.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _field,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Host:port',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Connect')),
      ],
    );
  }
}

/// Details for one device plus a shortcut into the invite flow.
Future<void> showDeviceActionsSheet(
  BuildContext context,
  EcosystemDevice device,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => _DeviceActionsSheet(device: device),
  );
}

/// Lists ecosystems this device can still be invited to.
Future<void> showInviteSheet(BuildContext context, EcosystemDevice device) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => _InviteSheet(device: device),
  );
}

class _DeviceActionsSheet extends StatelessWidget {
  const _DeviceActionsSheet({required this.device});

  final EcosystemDevice device;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<Ecosystem> shared = controller.ecosystems
        .where((ecosystem) => ecosystem.contains(device.id))
        .toList();

    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GlassPanel(
              blur: 28,
              tint: AmethystColors.surface,
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: AmethystColors.amethyst.withValues(
                              alpha: 0.18,
                            ),
                          ),
                          child: Icon(
                            device.platform.icon,
                            size: 22,
                            color: AmethystColors.amethystLight,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                device.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleLarge?.copyWith(fontSize: 19),
                              ),
                              Text(
                                '${device.platform.label} · ${lastSeenLabel(device)}',
                                style: text.bodySmall?.copyWith(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusChip(
                          label: device.status.label,
                          color: statusColor(device.status),
                          pulse: device.isOnline,
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Operating system',
                      style: text.titleSmall?.copyWith(fontSize: 12.5),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      device.osVersion.isEmpty
                          ? device.platform.label
                          : device.osVersion,
                      style: text.bodySmall?.copyWith(fontSize: 12),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Shared ecosystems',
                      style: text.titleSmall?.copyWith(fontSize: 12.5),
                    ),
                    const SizedBox(height: 6),
                    if (shared.isEmpty)
                      Text(
                        'No shared ecosystem yet. Invitations are the only way in.',
                        style: text.bodySmall?.copyWith(fontSize: 12),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final Ecosystem ecosystem in shared)
                            StatusChip(
                              label: ecosystem.name,
                              color: AmethystColors.amethystLight,
                              icon: Icons.diamond_outlined,
                            ),
                        ],
                      ),
                    const SizedBox(height: 18),
                    GlowButton(
                      label: 'Invite to an ecosystem',
                      icon: Icons.group_add_outlined,
                      expand: true,
                      compact: true,
                      onPressed: () {
                        Navigator.of(context).pop();
                        showInviteSheet(context, device);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () =>
                          _confirmRemove(context, controller, device),
                      style: TextButton.styleFrom(
                        foregroundColor: AmethystColors.danger,
                      ),
                      icon: const Icon(Icons.link_off_rounded, size: 17),
                      label: const Text('Remove device'),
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

Future<void> _confirmRemove(
  BuildContext context,
  EcosystemController controller,
  EcosystemDevice device,
) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: Text('Remove ${device.name}?'),
      content: Text(
        'This forgets ${device.name} on this device and blocks it from '
        'reconnecting with its old credentials. Ecosystems you created will '
        'remove it as a member. Chat history and files are not deleted, and '
        'data on ${device.name} is not touched.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(foregroundColor: AmethystColors.danger),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final NavigatorState navigator = Navigator.of(context);
  final bool removed = await controller.removeDevice(device.id);
  navigator.pop();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        removed
            ? '${device.name} was removed.'
            : 'Could not remove ${device.name}.',
      ),
    ),
  );
}

class _InviteSheet extends StatelessWidget {
  const _InviteSheet({required this.device});

  final EcosystemDevice device;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    final List<Ecosystem> candidates = controller.ecosystems
        .where(
          (ecosystem) =>
              ecosystem.createdBy == controller.deviceId &&
              ecosystem.contains(controller.deviceId) &&
              !ecosystem.contains(device.id),
        )
        .toList();
    final bool hasPending = controller.outgoingInvitations.any(
      (Invitation invitation) => invitation.toDeviceId == device.id,
    );

    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GlassPanel(
              blur: 28,
              tint: AmethystColors.surface,
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Invite ${device.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge?.copyWith(fontSize: 20),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    device.isOnline
                        ? 'Pick an ecosystem. The invitation appears on the other device immediately.'
                        : 'This device is offline right now; the invitation is delivered when it returns.',
                    style: text.bodySmall?.copyWith(fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  if (candidates.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(
                        'No ecosystem available. Create one first, or this device '
                        'is already in all of yours.',
                        style: text.bodySmall,
                      ),
                    )
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        children: [
                          for (final Ecosystem ecosystem in candidates)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _InviteRow(
                                ecosystem: ecosystem,
                                device: device,
                                pending: controller.outgoingInvitations.any(
                                  (Invitation invitation) =>
                                      invitation.ecosystemId == ecosystem.id &&
                                      invitation.toDeviceId == device.id,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (hasPending) ...[
                    const SizedBox(height: 6),
                    Text(
                      'An invitation is already pending. Sending another one is '
                      'rejected until it expires or is cancelled.',
                      style: text.bodySmall?.copyWith(fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InviteRow extends StatelessWidget {
  const _InviteRow({
    required this.ecosystem,
    required this.device,
    required this.pending,
  });

  final Ecosystem ecosystem;
  final EcosystemDevice device;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: 16,
      onTap: pending
          ? null
          : () async {
              final ScaffoldMessengerState messenger = ScaffoldMessenger.of(
                context,
              );
              final NavigatorState navigator = Navigator.of(context);
              final bool sent = await controller.inviteDevice(
                ecosystem.id,
                device.id,
              );
              navigator.pop();
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    sent
                        ? 'Invitation sent to ${device.name}'
                        : 'That invitation is already pending',
                  ),
                ),
              );
            },
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ecosystem.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(
                    fontSize: 13.5,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                Text(
                  '${ecosystem.members.length} '
                  '${ecosystem.members.length == 1 ? 'member' : 'members'}',
                  style: text.bodySmall?.copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (pending)
            const StatusChip(
              label: 'Pending',
              color: AmethystColors.warning,
              icon: Icons.schedule_rounded,
            )
          else
            const Icon(
              Icons.send_rounded,
              size: 17,
              color: AmethystColors.amethystLight,
            ),
        ],
      ),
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
