import 'package:material_ui/material_ui.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem.dart';
import '../../../data/models/ecosystem_device.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';

/// Creates an ecosystem and invites the selected nearby devices.
Future<Ecosystem?> showCreateEcosystemSheet(BuildContext context) {
  return showModalBottomSheet<Ecosystem>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => const _CreateEcosystemSheet(),
  );
}

class _CreateEcosystemSheet extends StatefulWidget {
  const _CreateEcosystemSheet();

  @override
  State<_CreateEcosystemSheet> createState() => _CreateEcosystemSheetState();
}

class _CreateEcosystemSheetState extends State<_CreateEcosystemSheet> {
  final TextEditingController _name = TextEditingController();
  final Set<String> _selected = {};
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) EcosystemScope.read(context).scan();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final EcosystemController controller = EcosystemScope.read(context);
    if (_name.text.trim().isEmpty || _creating) return;
    setState(() => _creating = true);
    final Ecosystem? ecosystem = await controller.createEcosystem(
      name: _name.text,
      deviceIds: _selected.toList(),
    );
    if (!mounted) return;
    if (ecosystem != null) {
      Navigator.of(context).pop(ecosystem);
    } else {
      setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<EcosystemDevice> others = controller.devices
        .where((EcosystemDevice device) => !device.isSelf)
        .toList();
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.86;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: GlassPanel(
                blur: 28,
                tint: AmethystColors.surface,
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    const SizedBox(height: 20),
                    Text(
                      'Create ecosystem',
                      style: text.headlineMedium?.copyWith(fontSize: 24),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Give it a name, then invite the devices that belong in it.',
                      style: text.bodySmall?.copyWith(fontSize: 12),
                    ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: _name,
                      autofocus: false,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _create(),
                      style: const TextStyle(
                        fontSize: 14,
                        color: AmethystColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: 'e.g. My Workspace',
                        hintStyle: const TextStyle(
                          color: AmethystColors.textMuted,
                        ),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.05),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 15,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: AmethystColors.amethyst,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const Icon(
                          Icons.devices_other_rounded,
                          size: 16,
                          color: AmethystColors.amethystLight,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Nearby devices',
                          style: text.titleSmall?.copyWith(fontSize: 13),
                        ),
                        const Spacer(),
                        if (controller.isScanning)
                          const StatusChip(
                            label: 'Scanning',
                            color: AmethystColors.glint,
                            pulse: true,
                          )
                        else
                          StatusChip(
                            label: '${others.length} found',
                            color: AmethystColors.amethystLight,
                            icon: Icons.wifi_tethering_rounded,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: others.isEmpty
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                vertical: 26,
                                horizontal: 16,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                color: Colors.white.withValues(alpha: 0.03),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.07),
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.radar_rounded,
                                    size: 26,
                                    color: AmethystColors.textMuted,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'No other devices found yet',
                                    style: text.titleSmall?.copyWith(
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Open Amethyst Ecos on another device on this Wi-Fi. '
                                    'You can also create the ecosystem now and invite it later.',
                                    textAlign: TextAlign.center,
                                    style: text.bodySmall?.copyWith(
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              children: [
                                for (final EcosystemDevice device in others)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: _SelectableDevice(
                                      device: device,
                                      selected: _selected.contains(device.id),
                                      onTap: () => setState(() {
                                        if (!_selected.remove(device.id)) {
                                          _selected.add(device.id);
                                        }
                                      }),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 16),
                    GlowButton(
                      label: _selected.isEmpty
                          ? 'Create ecosystem'
                          : 'Create and invite ${_selected.length}',
                      icon: Icons.diamond_rounded,
                      expand: true,
                      busy: _creating,
                      onPressed: _name.text.trim().isEmpty ? null : _create,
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

class _SelectableDevice extends StatelessWidget {
  const _SelectableDevice({
    required this.device,
    required this.selected,
    required this.onTap,
  });

  final EcosystemDevice device;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected
              ? AmethystColors.amethyst.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.03),
          border: Border.all(
            color: selected
                ? AmethystColors.amethyst.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                color: AmethystColors.amethyst.withValues(alpha: 0.16),
              ),
              child: Icon(
                device.platform.icon,
                size: 18,
                color: AmethystColors.amethystLight,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(
                      fontSize: 13,
                      color: AmethystColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${device.platform.label} · ${device.status.label}',
                    style: text.bodySmall?.copyWith(fontSize: 11),
                  ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 20,
              color: selected
                  ? AmethystColors.amethyst
                  : AmethystColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
