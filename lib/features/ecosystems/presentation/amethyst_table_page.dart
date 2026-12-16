import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/formatting.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/chat_message.dart';
import '../../../data/models/ecosystem.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';

/// The Amethyst Table: one private conversation per ecosystem.
class AmethystTablePage extends StatefulWidget {
  const AmethystTablePage({super.key, required this.ecosystemId});

  final String ecosystemId;

  @override
  State<AmethystTablePage> createState() => _AmethystTablePageState();
}

class _AmethystTablePageState extends State<AmethystTablePage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _composer = TextEditingController();
  EcosystemController? _controller;
  bool _opened = false;
  bool _loadingOlder = false;
  int _lastCount = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = EcosystemScope.of(context);
    if (_opened) return;
    _opened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final EcosystemController? controller = _controller;
      if (controller == null) return;
      controller.setTableVisible(widget.ecosystemId, true);
      await controller.openTable(widget.ecosystemId);
      if (mounted) _jumpToBottom();
    });
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _controller?.setTableVisible(widget.ecosystemId, false);
    _scroll.dispose();
    _composer.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels > 90 || _loadingOlder) return;
    final EcosystemController? controller = _controller;
    if (controller == null || controller.historyComplete(widget.ecosystemId)) {
      return;
    }
    _loadingOlder = true;
    final double extentBefore = _scroll.position.maxScrollExtent;
    controller.loadOlder(widget.ecosystemId).whenComplete(() {
      _loadingOlder = false;
      if (!mounted) return;
      // Prepending older messages grows the list upwards; keep the reader's
      // place instead of jumping back to the beginning.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        final double delta = _scroll.position.maxScrollExtent - extentBefore;
        if (delta > 0) _scroll.jumpTo(_scroll.position.pixels + delta);
      });
    });
  }

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  void _scrollToBottom({bool animate = true}) {
    if (!_scroll.hasClients) return;
    final double target = _scroll.position.maxScrollExtent;
    if (animate) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  Future<void> _send() async {
    final String text = _composer.text;
    if (text.trim().isEmpty) return;
    _composer.clear();
    await _controller?.sendMessage(widget.ecosystemId, text);
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final Ecosystem? ecosystem = controller.ecosystemById(widget.ecosystemId);
    final TextTheme text = Theme.of(context).textTheme;

    return AmethystBackdrop(
      animate: controller.motionEnabled,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              _TableHeader(ecosystem: ecosystem),
              Expanded(
                child: ecosystem == null
                    ? _Notice(
                        title: 'This table is closed',
                        body: 'The ecosystem was deleted or you no longer have access.',
                      )
                    : !ecosystem.contains(controller.deviceId)
                    ? _Notice(
                        title: 'Access revoked',
                        body: 'Only accepted members can read or write this table.',
                      )
                    : _buildConversation(controller, ecosystem, text),
              ),
              if (ecosystem != null && ecosystem.contains(controller.deviceId))
                _Composer(
                  controller: _composer,
                  ecosystemName: ecosystem.name,
                  onSend: _send,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConversation(
    EcosystemController controller,
    Ecosystem ecosystem,
    TextTheme text,
  ) {
    final List<ChatMessage> messages = controller.messagesFor(ecosystem.id);
    final bool loaded = controller.historyLoaded(ecosystem.id);

    if (messages.length != _lastCount) {
      final bool added = messages.length > _lastCount;
      final bool nearBottom =
          !_scroll.hasClients ||
          _scroll.position.maxScrollExtent - _scroll.position.pixels < 160;
      _lastCount = messages.length;
      if (added && nearBottom) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      }
    }

    if (!loaded) {
      return const Center(
        child: SizedBox.square(
          dimension: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AmethystColors.amethystLight,
          ),
        ),
      );
    }

    final bool canLoadOlder = !controller.historyComplete(ecosystem.id);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: messages.isEmpty
            ? _EmptyTable(ecosystem: ecosystem)
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
                itemCount: messages.length + (canLoadOlder ? 1 : 0),
                itemBuilder: (context, index) {
                  if (canLoadOlder && index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Center(
                        child: Text(
                          _loadingOlder
                              ? 'Loading earlier messages…'
                              : 'Scroll up for earlier messages',
                          style: text.bodySmall?.copyWith(fontSize: 10.5),
                        ),
                      ),
                    );
                  }
                  final ChatMessage message =
                      messages[canLoadOlder ? index - 1 : index];
                  return _MessageBubble(message: message);
                },
              ),
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.ecosystem});

  final Ecosystem? ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final int online = ecosystem == null
        ? 0
        : ecosystem!.members
              .where(
                (EcosystemMember member) =>
                    member.deviceId == controller.deviceId ||
                    controller.deviceFor(member.deviceId)?.isOnline == true,
              )
              .length;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
      ),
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
          const AmethystShard(size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ecosystem == null
                      ? 'Amethyst Table'
                      : '${ecosystem!.name} Table',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    fontSize: 15,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                Text(
                  '${Format.memberCount(ecosystem?.members.length ?? 0)} · '
                  '$online online',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(fontSize: 10.5),
                ),
              ],
            ),
          ),
          if (ecosystem != null) _ConnectedChip(ecosystem: ecosystem!),
        ],
      ),
    );
  }
}

class _ConnectedChip extends StatelessWidget {
  const _ConnectedChip({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final bool connected = ecosystem.members.any(
      (EcosystemMember member) =>
          member.deviceId != controller.deviceId &&
          controller.isConnected(member.deviceId),
    );
    return StatusChip(
      label: connected ? 'Connected' : 'Local',
      color: connected ? AmethystColors.success : AmethystColors.amethystLight,
      pulse: connected,
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool mine = message.mine;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 4),
              child: Text(
                message.senderName,
                style: text.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: AmethystColors.amethystLight,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Container(
            constraints: const BoxConstraints(maxWidth: 560),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(mine ? 16 : 4),
                bottomRight: Radius.circular(mine ? 4 : 16),
              ),
              gradient: mine
                  ? const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF7B4FE0), Color(0xFF4A2792)],
                    )
                  : null,
              color: mine ? null : Colors.white.withValues(alpha: 0.055),
              border: Border.all(
                color: mine
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Text(
              message.body,
              style: text.bodyMedium?.copyWith(
                fontSize: 13.5,
                height: 1.38,
                color: AmethystColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                Format.messageStamp(message.createdAt),
                style: text.bodySmall?.copyWith(fontSize: 9.5),
              ),
              if (mine) ...[
                const SizedBox(width: 4),
                _DeliveryIcon(status: message.status),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _DeliveryIcon extends StatelessWidget {
  const _DeliveryIcon({required this.status});

  final MessageStatus status;

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      MessageStatus.queued => const Tooltip(
        message: 'Waiting for a connection',
        child: Icon(
          Icons.schedule_rounded,
          size: 11,
          color: AmethystColors.textMuted,
        ),
      ),
      MessageStatus.sent => const Tooltip(
        message: 'Sent',
        child: Icon(
          Icons.check_rounded,
          size: 12,
          color: AmethystColors.textMuted,
        ),
      ),
      MessageStatus.delivered => const Tooltip(
        message: 'Delivered',
        child: Icon(
          Icons.done_all_rounded,
          size: 12,
          color: AmethystColors.glint,
        ),
      ),
    };
  }
}

class _EmptyTable extends StatelessWidget {
  const _EmptyTable({required this.ecosystem});

  final Ecosystem ecosystem;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool alone = ecosystem.members.length <= 1;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AmethystShard(size: 72),
            const SizedBox(height: 16),
            Text(
              'The table is set',
              style: text.titleLarge?.copyWith(fontSize: 20),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Text(
                alone
                    ? 'Invite a device to ${ecosystem.name} from the ecosystem screen, '
                          'then start the conversation here.'
                    : 'This is the beginning of ${ecosystem.name}\'s conversation. '
                          'Only its members can read it.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  fontSize: 12.5,
                  color: AmethystColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlassPanel(
          padding: const EdgeInsets.all(24),
          borderRadius: 22,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_outline_rounded,
                size: 26,
                color: AmethystColors.textMuted,
              ),
              const SizedBox(height: 10),
              Text(title, style: text.titleMedium),
              const SizedBox(height: 4),
              Text(body, textAlign: TextAlign.center, style: text.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.ecosystemName,
    required this.onSend,
  });

  final TextEditingController controller;
  final String ecosystemName;
  final Future<void> Function() onSend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: AmethystColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Message $ecosystemName',
                    hintStyle: const TextStyle(
                      color: AmethystColors.textMuted,
                      fontSize: 13,
                    ),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(
                        color: Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(
                        color: AmethystColors.amethyst,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Send',
                onPressed: onSend,
                style: IconButton.styleFrom(
                  backgroundColor: AmethystColors.amethyst.withValues(
                    alpha: 0.2,
                  ),
                  padding: const EdgeInsets.all(12),
                ),
                icon: const Icon(
                  Icons.send_rounded,
                  size: 18,
                  color: AmethystColors.amethystLight,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
