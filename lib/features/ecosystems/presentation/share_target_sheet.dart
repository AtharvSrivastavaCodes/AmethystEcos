import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../state/ecosystem_controller.dart';

/// Asks which ecosystem should receive files shared from another Android app.
Future<void> showShareTargetSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext sheetContext) => const _ShareTargetSheet(),
  );
}

class _ShareTargetSheet extends StatefulWidget {
  const _ShareTargetSheet();

  @override
  State<_ShareTargetSheet> createState() => _ShareTargetSheetState();
}

class _ShareTargetSheetState extends State<_ShareTargetSheet> {
  String? _selectedId;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<Ecosystem> ecosystems = [
      for (final Ecosystem ecosystem in controller.ecosystems)
        if (ecosystem.contains(controller.deviceId)) ecosystem,
    ];
    final int fileCount = controller.pendingSharedFiles.length;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        decoration: BoxDecoration(
          color: AmethystColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.upload_file_rounded,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      fileCount == 1
                          ? 'Share 1 file to an ecosystem'
                          : 'Share $fileCount files to an ecosystem',
                      style: text.titleMedium?.copyWith(fontSize: 16),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Choose where to post the attachment in Amethyst Table.',
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
              const SizedBox(height: 12),
              if (ecosystems.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.diamond_outlined,
                        size: 30,
                        color: AmethystColors.textMuted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Create or join an ecosystem first, then share the file again.',
                        textAlign: TextAlign.center,
                        style: text.bodyMedium?.copyWith(
                          fontSize: 12.5,
                          color: AmethystColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: ecosystems.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Ecosystem ecosystem = ecosystems[index];
                      final bool selected = _selectedId == ecosystem.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: _busy
                              ? null
                              : () =>
                                    setState(() => _selectedId = ecosystem.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? AmethystColors.amethyst.withValues(
                                      alpha: 0.2,
                                    )
                                  : Colors.white.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: selected
                                    ? AmethystColors.amethyst
                                    : Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  selected
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 20,
                                  color: selected
                                      ? AmethystColors.amethystLight
                                      : AmethystColors.textMuted,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        ecosystem.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodyMedium?.copyWith(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: AmethystColors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        '${ecosystem.members.length} members',
                                        style: text.bodySmall?.copyWith(
                                          fontSize: 10.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              if (ecosystems.isNotEmpty)
                GlowButton(
                  label: _busy ? 'Sharing…' : 'Share to ecosystem',
                  icon: Icons.send_rounded,
                  expand: true,
                  onPressed: _busy || _selectedId == null
                      ? null
                      : () => unawaited(_confirm(controller)),
                ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        controller.dismissIncomingShares();
                        Navigator.of(context).pop();
                      },
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirm(EcosystemController controller) async {
    final String? ecosystemId = _selectedId;
    if (ecosystemId == null) return;
    setState(() => _busy = true);
    await controller.shareIncomingFilesTo(ecosystemId);
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }
}
