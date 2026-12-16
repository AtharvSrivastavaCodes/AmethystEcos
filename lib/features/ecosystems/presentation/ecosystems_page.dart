import 'package:material_ui/material_ui.dart';

import '../../../core/formatting.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/ecosystem.dart';
import '../../../data/models/invitation.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import 'create_ecosystem_sheet.dart';
import 'ecosystem_navigation.dart';

/// Home: the ecosystems this device belongs to.
class EcosystemsPage extends StatelessWidget {
  const EcosystemsPage({super.key, this.onOpenDevices});

  final VoidCallback? onOpenDevices;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<Ecosystem> ecosystems = controller.ecosystems;
    final List<Invitation> invitations = controller.incomingInvitations;

    return PageLayout(
      header: SectionHeader(
        eyebrow: 'Your ecosystems',
        title: 'Ecosystems',
        subtitle:
            '${ecosystems.length} ${ecosystems.length == 1 ? 'ecosystem' : 'ecosystems'} on this device · '
            '${controller.onlineCount} ${controller.onlineCount == 1 ? 'device' : 'devices'} nearby.',
        trailing: GlowButton(
          label: 'New ecosystem',
          icon: Icons.add_rounded,
          onPressed: () async {
            final Ecosystem? created = await showCreateEcosystemSheet(context);
            if (created != null && context.mounted) {
              await openEcosystem(context, created.id);
            }
          },
        ),
      ),
      children: [
        if (controller.error != null) ...[
          _Banner(
            icon: Icons.error_outline_rounded,
            color: AmethystColors.danger,
            title: 'Something went wrong',
            body: controller.error!,
          ),
          const SizedBox(height: 14),
        ],
        if (controller.notice != null) ...[
          _Banner(
            icon: Icons.info_outline_rounded,
            color: AmethystColors.warning,
            title: 'Network update',
            body: controller.notice!,
            action: IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close_rounded, size: 16),
              onPressed: controller.clearNotice,
            ),
          ),
          const SizedBox(height: 14),
        ],
        _ThisDeviceCard(controller: controller, onOpenDevices: onOpenDevices),
        if (invitations.isNotEmpty) ...[
          const SizedBox(height: 18),
          _InvitationPreview(
            invitation: invitations.first,
            total: invitations.length,
          ),
        ],
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, constraints) {
            final bool showHint =
                ecosystems.isNotEmpty && constraints.maxWidth >= 560;
            return Row(
              children: [
                Expanded(
                  child: Text(
                    'Your ecosystems',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge,
                  ),
                ),
                if (showHint) ...[
                  const SizedBox(width: 12),
                  Text(
                    'Each one has its own Amethyst Table',
                    style: text.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        if (ecosystems.isEmpty)
          _EmptyEcosystems(
            onCreate: () async {
              final Ecosystem? created = await showCreateEcosystemSheet(
                context,
              );
              if (created != null && context.mounted) {
                await openEcosystem(context, created.id);
              }
            },
            onOpenDevices: onOpenDevices,
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final int columns = constraints.maxWidth >= 980
                  ? 3
                  : constraints.maxWidth >= 620
                  ? 2
                  : 1;
              const double gap = 14;
              final double width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final Ecosystem ecosystem in ecosystems)
                    SizedBox(
                      width: width,
                      child: _EcosystemCard(ecosystem: ecosystem),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _EcosystemCard extends StatelessWidget {
  const _EcosystemCard({required this.ecosystem});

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
    final int unread = controller.unreadFor(ecosystem.id);

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 22,
      tint: AmethystColors.surface,
      glowColor: AmethystColors.amethyst,
      onTap: () => openEcosystem(context, ecosystem.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0x33B98BFF), Color(0x154A2792)],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: const Center(child: AmethystShard(size: 26)),
              ),
              const SizedBox(width: 12),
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
                    const SizedBox(height: 2),
                    Text(
                      '$online/${ecosystem.members.length} online · '
                      '${Format.memberCount(ecosystem.members.length)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              if (unread > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AmethystColors.bloom,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$unread',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF210A2A),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: _MemberStack(
              members: ecosystem.members,
              onlineIds: {
                for (final EcosystemMember member in ecosystem.members)
                  if (member.deviceId == controller.deviceId ||
                      controller.deviceFor(member.deviceId)?.isOnline == true)
                    member.deviceId,
              },
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: GlowButton(
                  label: 'Open Amethyst Table',
                  icon: Icons.forum_rounded,
                  compact: true,
                  onPressed: () => openAmethystTable(context, ecosystem.id),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: AmethystColors.textMuted,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MemberStack extends StatelessWidget {
  const _MemberStack({required this.members, required this.onlineIds});

  final List<EcosystemMember> members;
  final Set<String> onlineIds;

  @override
  Widget build(BuildContext context) {
    final List<EcosystemMember> visible = members.take(4).toList();
    // Positioned children give a bare Stack no intrinsic width, so reserve it.
    final double width = visible.length * 20.0 + 28.0;
    return SizedBox(
      width: width,
      height: 28,
      child: Stack(
        children: [
          for (int i = 0; i < visible.length; i++)
            Positioned(
              left: i * 20.0,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AmethystColors.surfaceHigh,
                  border: Border.all(
                    color: onlineIds.contains(visible[i].deviceId)
                        ? AmethystColors.success.withValues(alpha: 0.7)
                        : Colors.white.withValues(alpha: 0.12),
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  visible[i].platform.icon,
                  size: 13,
                  color: AmethystColors.amethystLight,
                ),
              ),
            ),
          if (members.length > 4)
            Positioned(
              left: visible.length * 20.0,
              child: Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AmethystColors.surfaceHigh,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Text(
                  '+${members.length - 4}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: AmethystColors.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InvitationPreview extends StatelessWidget {
  const _InvitationPreview({required this.invitation, required this.total});

  final Invitation invitation;
  final int total;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return GlassPanel(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      glowColor: AmethystColors.bloom,
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: AmethystColors.bloom.withValues(alpha: 0.16),
            ),
            child: const Icon(
              Icons.mark_email_unread_rounded,
              size: 19,
              color: AmethystColors.bloom,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  total == 1
                      ? 'Invitation to ${invitation.ecosystemName}'
                      : '$total invitations waiting',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(
                    fontSize: 13.5,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                Text(
                  'From ${invitation.fromDeviceName} · ${Format.remaining(invitation.expiresAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GlowButton(
            label: 'Accept',
            compact: true,
            onPressed: () => controller.acceptInvitation(invitation.id),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Decline',
            icon: const Icon(
              Icons.close_rounded,
              size: 17,
              color: AmethystColors.textMuted,
            ),
            onPressed: () => controller.rejectInvitation(invitation.id),
          ),
        ],
      ),
    );
  }
}

class _ThisDeviceCard extends StatelessWidget {
  const _ThisDeviceCard({required this.controller, this.onOpenDevices});

  final EcosystemController controller;
  final VoidCallback? onOpenDevices;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool compact = constraints.maxWidth < 520;
          final Widget identity = Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(
                    colors: [Color(0x33B98BFF), Color(0x124A2792)],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Icon(
                  controller.devicePlatform.icon,
                  size: 20,
                  color: AmethystColors.amethystLight,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontSize: 14,
                        color: AmethystColors.textPrimary,
                      ),
                    ),
                    Text(
                      'This device · ${controller.devicePlatform.label}',
                      style: text.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          );

          final Widget status = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusChip(
                label: controller.isScanning
                    ? 'Scanning'
                    : '${controller.onlineCount} nearby',
                color: controller.isScanning
                    ? AmethystColors.glint
                    : AmethystColors.success,
                pulse: controller.isScanning,
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Find devices',
                onPressed: controller.scan,
                icon: const Icon(
                  Icons.radar_rounded,
                  size: 18,
                  color: AmethystColors.amethystLight,
                ),
              ),
              IconButton(
                tooltip: 'All devices',
                onPressed: onOpenDevices,
                icon: const Icon(
                  Icons.devices_other_rounded,
                  size: 18,
                  color: AmethystColors.textSecondary,
                ),
              ),
            ],
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                identity,
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerRight, child: status),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: identity),
              status,
            ],
          );
        },
      ),
    );
  }
}

class _EmptyEcosystems extends StatelessWidget {
  const _EmptyEcosystems({required this.onCreate, this.onOpenDevices});

  final VoidCallback onCreate;
  final VoidCallback? onOpenDevices;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return GlassPanel(
      padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 24),
      borderRadius: 24,
      child: Column(
        children: [
          const AmethystShard(size: 64),
          const SizedBox(height: 16),
          Text(
            'No ecosystems yet',
            style: text.titleLarge?.copyWith(fontSize: 20),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              'Create your first ecosystem and invite a device on this Wi-Fi. '
              'Every ecosystem gets its own Amethyst Table.',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(
                fontSize: 12.5,
                color: AmethystColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              GlowButton(
                label: 'Create ecosystem',
                icon: Icons.add_rounded,
                onPressed: onCreate,
              ),
              GlowButton(
                label: 'See devices',
                icon: Icons.devices_other_rounded,
                variant: GlowButtonVariant.ghost,
                onPressed: onOpenDevices,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: text.titleSmall?.copyWith(
                    fontSize: 12.5,
                    color: color,
                  ),
                ),
                Text(body, style: text.bodySmall?.copyWith(fontSize: 11.5)),
              ],
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
