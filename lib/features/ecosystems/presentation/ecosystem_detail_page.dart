import 'package:material_ui/material_ui.dart';

import '../../../core/formatting.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem.dart';
import '../../../data/models/ecosystem_device.dart';
import '../../../data/models/invitation.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import '../../devices/presentation/widgets/device_card.dart';
import 'ecosystem_navigation.dart';

/// One ecosystem: its members, invitations and access to its Amethyst Table.
class EcosystemDetailPage extends StatelessWidget {
  const EcosystemDetailPage({super.key, required this.ecosystemId});

  final String ecosystemId;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final Ecosystem? ecosystem = controller.ecosystemById(ecosystemId);

    return AmethystBackdrop(
      animate: controller.motionEnabled,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: ecosystem == null
              ? _GoneView(onBack: () => Navigator.of(context).maybePop())
              : Column(
                  children: [
                    _TopBar(ecosystem: ecosystem),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 900),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _Hero(ecosystem: ecosystem),
                                const SizedBox(height: 18),
                                _MembersCard(ecosystem: ecosystem),
                                if (ecosystem.createdBy ==
                                    controller.deviceId) ...[
                                  const SizedBox(height: 18),
                                  _AddDevicesCard(ecosystem: ecosystem),
                                ],
                                const SizedBox(height: 18),
                                _OutgoingInvites(ecosystem: ecosystem),
                                const SizedBox(height: 18),
                                _DangerCard(ecosystem: ecosystem),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _GoneView extends StatelessWidget {
  const _GoneView({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AmethystShard(size: 72),
            const SizedBox(height: 18),
            Text(
              'This ecosystem is no longer available',
              style: text.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              'You left it, were removed, or the creator deleted it.',
              textAlign: TextAlign.center,
              style: text.bodySmall,
            ),
            const SizedBox(height: 20),
            GlowButton(
              label: 'Back',
              icon: Icons.arrow_back_rounded,
              onPressed: onBack,
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final bool isCreator = ecosystem.createdBy == controller.deviceId;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 14, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(
              Icons.arrow_back_rounded,
              color: AmethystColors.textSecondary,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ecosystem.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    fontSize: 16,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                Text(
                  Format.memberCount(ecosystem.members.length),
                  style: text.bodySmall?.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Ecosystem options',
            color: AmethystColors.surfaceHigh,
            icon: const Icon(
              Icons.more_horiz_rounded,
              color: AmethystColors.textSecondary,
            ),
            onSelected: (String value) async {
              switch (value) {
                case 'rename':
                  await _rename(context, ecosystem);
                case 'leave':
                  await _leave(context, ecosystem);
                case 'delete':
                  await _delete(context, ecosystem);
              }
            },
            itemBuilder: (_) => [
              if (isCreator)
                const PopupMenuItem<String>(
                  value: 'rename',
                  child: Text('Rename ecosystem'),
                ),
              const PopupMenuItem<String>(
                value: 'leave',
                child: Text('Leave ecosystem'),
              ),
              if (isCreator)
                const PopupMenuItem<String>(
                  value: 'delete',
                  child: Text('Delete ecosystem'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static Future<void> _rename(BuildContext context, Ecosystem ecosystem) async {
    final EcosystemController controller = EcosystemScope.read(context);
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialName: ecosystem.name),
    );
    if (name != null) await controller.renameEcosystem(ecosystem.id, name);
  }

  static Future<void> _leave(BuildContext context, Ecosystem ecosystem) async {
    final EcosystemController controller = EcosystemScope.read(context);
    final bool confirmed = await _confirm(
      context,
      title: 'Leave ${ecosystem.name}?',
      body:
          'You will lose access to its Amethyst Table and local history. '
          'Other members stay in the ecosystem.',
      confirmLabel: 'Leave',
      destructive: true,
    );
    if (!confirmed) return;
    await controller.leaveEcosystem(ecosystem.id);
    if (context.mounted) Navigator.of(context).maybePop();
  }

  static Future<void> _delete(BuildContext context, Ecosystem ecosystem) async {
    final EcosystemController controller = EcosystemScope.read(context);
    final bool confirmed = await _confirm(
      context,
      title: 'Delete ${ecosystem.name}?',
      body:
          'Every member loses access to this ecosystem and its Amethyst Table. '
          'This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed) return;
    await controller.deleteEcosystem(ecosystem.id);
    if (context.mounted) Navigator.of(context).maybePop();
  }
}

/// Owns its text controller so it is disposed with the dialog route, not while
/// the closing animation is still using it.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _field = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_field.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AmethystColors.surfaceHigh,
      title: const Text('Rename ecosystem'),
      content: TextField(
        controller: _field,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Ecosystem name'),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final bool? result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AmethystColors.surfaceHigh,
      title: Text(title),
      content: Text(body, style: const TextStyle(fontSize: 13)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(
            confirmLabel,
            style: TextStyle(
              color: destructive
                  ? AmethystColors.danger
                  : AmethystColors.amethystLight,
            ),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

class _Hero extends StatelessWidget {
  const _Hero({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final int online = ecosystem.members
        .where(
          (EcosystemMember member) =>
              member.deviceId == controller.deviceId ||
              controller.deviceFor(member.deviceId)?.isOnline == true,
        )
        .length;

    return GlassPanel(
      padding: const EdgeInsets.all(22),
      borderRadius: 26,
      tint: AmethystColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              const StatusChip(
                label: 'Amethyst Table ready',
                color: AmethystColors.amethystLight,
                icon: Icons.forum_rounded,
              ),
              StatusChip(
                label: '$online online',
                color: AmethystColors.success,
                pulse: online > 0,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            ecosystem.name,
            style: text.headlineMedium?.copyWith(fontSize: 28),
          ),
          const SizedBox(height: 4),
          Text(
            'Created ${Format.day(ecosystem.createdAt)} · '
            '${Format.memberCount(ecosystem.members.length)}',
            style: text.bodyMedium?.copyWith(fontSize: 12.5),
          ),
          const SizedBox(height: 18),
          GlowButton(
            label: 'Open Amethyst Table',
            icon: Icons.forum_rounded,
            expand: true,
            onPressed: () => openAmethystTable(context, ecosystem.id),
          ),
        ],
      ),
    );
  }
}

class _MembersCard extends StatelessWidget {
  const _MembersCard({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final bool isCreator = ecosystem.createdBy == controller.deviceId;

    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.groups_2_outlined,
                size: 17,
                color: AmethystColors.amethystLight,
              ),
              const SizedBox(width: 8),
              Text('Members', style: text.titleMedium?.copyWith(fontSize: 15)),
              const Spacer(),
              Text(
                '${ecosystem.members.length}',
                style: text.bodySmall?.copyWith(fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final EcosystemMember member in ecosystem.members)
            _MemberRow(
              member: member,
              isSelf: member.deviceId == controller.deviceId,
              isCreator: member.deviceId == ecosystem.createdBy,
              online:
                  member.deviceId == controller.deviceId ||
                  controller.deviceFor(member.deviceId)?.isOnline == true,
              connected: controller.isConnected(member.deviceId),
              onRemove: isCreator && member.deviceId != controller.deviceId
                  ? () async {
                      final bool confirmed = await _confirm(
                        context,
                        title: 'Remove ${member.name}?',
                        body: 'They lose access to this ecosystem\'s Amethyst Table immediately.',
                        confirmLabel: 'Remove',
                        destructive: true,
                      );
                      if (confirmed) {
                        await controller.removeMember(
                          ecosystem.id,
                          member.deviceId,
                        );
                      }
                    }
                  : null,
            ),
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.member,
    required this.isSelf,
    required this.isCreator,
    required this.online,
    required this.connected,
    this.onRemove,
  });

  final EcosystemMember member;
  final bool isSelf;
  final bool isCreator;
  final bool online;
  final bool connected;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: AmethystColors.amethyst.withValues(alpha: 0.14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Icon(
              member.platform.icon,
              size: 18,
              color: AmethystColors.amethystLight,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        isSelf ? '${member.name} (you)' : member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          fontSize: 13.5,
                          color: AmethystColors.textPrimary,
                        ),
                      ),
                    ),
                    if (isCreator) ...[
                      const SizedBox(width: 6),
                      const StatusChip(
                        label: 'Creator',
                        color: AmethystColors.amethystLight,
                        icon: Icons.workspace_premium_rounded,
                      ),
                    ],
                  ],
                ),
                Text(
                  '${member.platform.label} · ${connected
                      ? 'Connected'
                      : online
                      ? 'Online'
                      : 'Offline'}',
                  style: text.bodySmall?.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: statusColor(
                online ? DeviceStatus.online : DeviceStatus.offline,
              ),
              boxShadow: online
                  ? [
                      BoxShadow(
                        color: AmethystColors.success.withValues(alpha: 0.6),
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
          ),
          if (onRemove != null)
            IconButton(
              tooltip: 'Remove member',
              onPressed: onRemove,
              icon: const Icon(
                Icons.person_remove_outlined,
                size: 17,
                color: AmethystColors.textMuted,
              ),
            ),
        ],
      ),
    );
  }
}

class _AddDevicesCard extends StatelessWidget {
  const _AddDevicesCard({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<EcosystemDevice> available = controller.devices
        .where(
          (EcosystemDevice device) =>
              !device.isSelf && !ecosystem.contains(device.id),
        )
        .toList();

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.person_add_alt_1_outlined,
                size: 17,
                color: AmethystColors.amethystLight,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Add a device',
                  style: text.titleMedium?.copyWith(fontSize: 15),
                ),
              ),
              GlowButton(
                label: controller.isScanning ? 'Scanning…' : 'Scan',
                icon: Icons.radar_rounded,
                compact: true,
                variant: GlowButtonVariant.ghost,
                busy: controller.isScanning,
                onPressed: controller.isScanning ? null : controller.scan,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            available.isEmpty
                ? 'No nearby devices to invite yet. Open AmethystEcos on another '
                      'device on this Wi-Fi and scan again.'
                : 'Invite one of the nearby devices to this ecosystem.',
            style: text.bodySmall?.copyWith(fontSize: 11.5),
          ),
          if (available.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final EcosystemDevice device in available)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: AmethystColors.amethyst.withValues(alpha: 0.12),
                      ),
                      child: Icon(
                        device.platform.icon,
                        size: 16,
                        color: AmethystColors.amethystLight,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall?.copyWith(
                              fontSize: 12.5,
                              color: AmethystColors.textPrimary,
                            ),
                          ),
                          Text(
                            '${device.platform.label} · ${device.status.label}',
                            style: text.bodySmall?.copyWith(fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                    GlowButton(
                      label: 'Invite',
                      compact: true,
                      onPressed: () async {
                        final bool sent = await controller.inviteDevice(
                          ecosystem.id,
                          device.id,
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: AmethystColors.surfaceHigh,
                            content: Text(
                              sent
                                  ? 'Invitation sent to ${device.name}.'
                                  : 'Could not send the invitation.',
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _OutgoingInvites extends StatelessWidget {
  const _OutgoingInvites({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<Invitation> pending = controller.outgoingInvitations
        .where(
          (Invitation invitation) => invitation.ecosystemId == ecosystem.id,
        )
        .toList();
    if (pending.isEmpty) return const SizedBox.shrink();

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.outbox_outlined,
                size: 17,
                color: AmethystColors.warning,
              ),
              const SizedBox(width: 8),
              Text(
                'Waiting for an answer',
                style: text.titleMedium?.copyWith(fontSize: 15),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final Invitation invitation in pending)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${controller.deviceFor(invitation.toDeviceId)?.name ?? 'A device'} · '
                      '${Format.remaining(invitation.expiresAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: () => controller.cancelInvitation(invitation.id),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        color: AmethystColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DangerCard extends StatelessWidget {
  const _DangerCard({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final bool isCreator = ecosystem.createdBy == controller.deviceId;

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This ecosystem',
            style: text.titleMedium?.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 10),
          Text(
            isCreator
                ? 'You created this ecosystem. Deleting it removes it for every member.'
                : 'Leaving removes your access to this ecosystem\'s table.',
            style: text.bodySmall?.copyWith(fontSize: 11.5),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              GlowButton(
                label: 'Leave ecosystem',
                icon: Icons.logout_rounded,
                variant: GlowButtonVariant.ghost,
                compact: true,
                onPressed: () async {
                  final bool confirmed = await _confirm(
                    context,
                    title: 'Leave ${ecosystem.name}?',
                    body: 'You will lose access to its Amethyst Table and local history.',
                    confirmLabel: 'Leave',
                    destructive: true,
                  );
                  if (!confirmed) return;
                  await controller.leaveEcosystem(ecosystem.id);
                  if (context.mounted) Navigator.of(context).maybePop();
                },
              ),
              if (isCreator)
                GlowButton(
                  label: 'Delete ecosystem',
                  icon: Icons.delete_outline_rounded,
                  variant: GlowButtonVariant.ghost,
                  compact: true,
                  onPressed: () async {
                    final bool confirmed = await _confirm(
                      context,
                      title: 'Delete ${ecosystem.name}?',
                      body: 'Every member loses access. This cannot be undone.',
                      confirmLabel: 'Delete',
                      destructive: true,
                    );
                    if (!confirmed) return;
                    await controller.deleteEcosystem(ecosystem.id);
                    if (context.mounted) Navigator.of(context).maybePop();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
