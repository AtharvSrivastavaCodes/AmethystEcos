import 'package:material_ui/material_ui.dart';

import '../../../core/formatting.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/invitation.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import '../../ecosystems/presentation/ecosystem_navigation.dart';

/// Incoming invitations and the invites this device is waiting on.
class InvitationsPage extends StatelessWidget {
  const InvitationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final List<Invitation> incoming = controller.incomingInvitations;
    final List<Invitation> outgoing = controller.outgoingInvitations;

    return PageLayout(
      maxWidth: 900,
      header: SectionHeader(
        eyebrow: 'Invitations',
        title: 'Invitations',
        subtitle: incoming.isEmpty
            ? 'Accepting an invitation adds you to that ecosystem only.'
            : '${incoming.length} ${incoming.length == 1 ? 'invitation is' : 'invitations are'} waiting for you.',
      ),
      children: [
        Text('Waiting for you', style: text.titleLarge?.copyWith(fontSize: 18)),
        const SizedBox(height: 12),
        if (incoming.isEmpty)
          GlassPanel(
            padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 22),
            borderRadius: 22,
            child: Column(
              children: [
                const Icon(
                  Icons.mark_email_read_outlined,
                  size: 30,
                  color: AmethystColors.textMuted,
                ),
                const SizedBox(height: 10),
                Text('No invitations right now', style: text.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'When a device on this Wi-Fi invites you to an ecosystem, '
                  'it appears here.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall,
                ),
              ],
            ),
          )
        else
          for (final Invitation invitation in incoming)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _IncomingCard(invitation: invitation),
            ),
        if (outgoing.isNotEmpty) ...[
          const SizedBox(height: 26),
          Text('Sent by you', style: text.titleLarge?.copyWith(fontSize: 18)),
          const SizedBox(height: 12),
          for (final Invitation invitation in outgoing)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _OutgoingCard(invitation: invitation),
            ),
        ],
      ],
    );
  }
}

class _IncomingCard extends StatelessWidget {
  const _IncomingCard({required this.invitation});

  final Invitation invitation;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 22,
      tint: AmethystColors.surface,
      glowColor: AmethystColors.bloom,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool narrow = constraints.maxWidth < 520;
          final Widget details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const StatusChip(
                    label: 'Invitation',
                    color: AmethystColors.bloom,
                    icon: Icons.mark_email_unread_rounded,
                  ),
                  const SizedBox(width: 8),
                  StatusChip(
                    label: Format.remaining(invitation.expiresAt),
                    color: AmethystColors.textSecondary,
                    icon: Icons.schedule_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                invitation.ecosystemName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleLarge?.copyWith(fontSize: 18),
              ),
              const SizedBox(height: 2),
              Text(
                'From ${invitation.fromDeviceName} · '
                '${Format.memberCount(invitation.members.length)}',
                style: text.bodySmall?.copyWith(fontSize: 12),
              ),
            ],
          );

          final Widget actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlowButton(
                label: 'Accept',
                icon: Icons.check_rounded,
                compact: true,
                onPressed: () async {
                  await controller.acceptInvitation(invitation.id);
                  if (context.mounted) {
                    await openEcosystem(context, invitation.ecosystemId);
                  }
                },
              ),
              GlowButton(
                label: 'Decline',
                variant: GlowButtonVariant.ghost,
                compact: true,
                onPressed: () => controller.rejectInvitation(invitation.id),
              ),
            ],
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [details, const SizedBox(height: 14), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: details),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _OutgoingCard extends StatelessWidget {
  const _OutgoingCard({required this.invitation});

  final Invitation invitation;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final String target =
        controller.deviceFor(invitation.toDeviceId)?.name ?? 'A device';

    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      borderRadius: 20,
      child: Row(
        children: [
          const Icon(
            Icons.outbox_outlined,
            size: 17,
            color: AmethystColors.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  invitation.ecosystemName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(
                    fontSize: 13.5,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                Text(
                  'Waiting for $target · ${Format.remaining(invitation.expiresAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => controller.cancelInvitation(invitation.id),
            child: const Text(
              'Cancel',
              style: TextStyle(fontSize: 12, color: AmethystColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
