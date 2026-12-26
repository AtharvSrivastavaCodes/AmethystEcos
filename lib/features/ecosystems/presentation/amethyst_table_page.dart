import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app.dart';
import '../../../core/formatting.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/files/file_open_service.dart';
import '../../../data/models/chat_message.dart';
import '../../../data/models/ecosystem.dart';
import '../../../data/models/file_attachment.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/file_drop_region.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import '../../../state/file_transfer_state.dart';

/// Intent used by the desktop keyboard shortcut that sends a message.
class _SendMessageIntent extends Intent {
  const _SendMessageIntent();
}

/// Intent used by Shift+Enter to insert a newline in the composer.
class _NewLineIntent extends Intent {
  const _NewLineIntent();
}

/// The Amethyst Table: one private conversation per ecosystem.
class AmethystTablePage extends StatefulWidget {
  const AmethystTablePage({super.key, required this.ecosystemId});

  final String ecosystemId;

  @override
  State<AmethystTablePage> createState() => _AmethystTablePageState();
}

class _AmethystTablePageState extends State<AmethystTablePage> with RouteAware {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _composer = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  EcosystemController? _controller;
  ModalRoute<void>? _route;
  bool _opened = false;
  bool _loadingOlder = false;
  bool _dragging = false;
  int _lastCount = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = EcosystemScope.of(context);
    final ModalRoute<void>? route = ModalRoute.of(context);
    if (route != null && !identical(route, _route)) {
      if (_route != null) amethystRouteObserver.unsubscribe(this);
      _route = route;
      amethystRouteObserver.subscribe(this, route);
    }
    if (_opened) return;
    _opened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final EcosystemController? controller = _controller;
      if (controller == null) return;
      _syncVisibility(true);
      await controller.openTable(widget.ecosystemId);
      if (mounted) _jumpToBottom();
    });
  }

  /// A table is visible only while its own route is current. A dialog or a
  /// pushed page on top keeps messages unread and notifications enabled.
  void _syncVisibility(bool visible) {
    final bool current = _route?.isCurrent ?? true;
    _controller?.setTableVisible(widget.ecosystemId, visible && current);
  }

  @override
  void didPush() {
    _syncVisibility(true);
  }

  @override
  void didPushNext() {
    _syncVisibility(false);
  }

  @override
  void didPopNext() {
    _syncVisibility(true);
  }

  @override
  void didPop() {
    _syncVisibility(false);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    amethystRouteObserver.unsubscribe(this);
    _controller?.setTableVisible(widget.ecosystemId, false);
    _scroll.dispose();
    _composer.dispose();
    _inputFocus.dispose();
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
    if (text.trim().isEmpty) {
      // Empty or whitespace-only input is never sent; keep the cursor ready.
      if (!_inputFocus.hasFocus) _inputFocus.requestFocus();
      return;
    }
    _composer.clear();
    // Sending must not move focus away from the message field.
    _inputFocus.requestFocus();
    await _controller?.sendMessage(widget.ecosystemId, text);
    if (!mounted) return;
    _inputFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToBottom();
      if (!_inputFocus.hasFocus) _inputFocus.requestFocus();
    });
  }

  /// Handles files dropped from the Windows or Linux file manager.
  Future<void> _onFilesDropped(List<String> paths) async {
    if (_dragging && mounted) setState(() => _dragging = false);
    final EcosystemController? controller = _controller;
    if (controller == null || paths.isEmpty) return;
    for (final String path in paths) {
      if (!mounted) return;
      await controller.shareFile(widget.ecosystemId, path);
    }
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
                child: FileDropRegion(
                  onDragEnter: () {
                    if (!_dragging) setState(() => _dragging = true);
                  },
                  onDragLeave: () {
                    if (_dragging) setState(() => _dragging = false);
                  },
                  onFilesDropped: _onFilesDropped,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ecosystem == null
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
                      IgnorePointer(
                        child: AnimatedOpacity(
                          duration: controller.motionEnabled
                              ? const Duration(milliseconds: 180)
                              : Duration.zero,
                          opacity: _dragging ? 1 : 0,
                          child: _DropOverlay(
                            ecosystemName: ecosystem?.name ?? 'this table',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (controller.uploads.isNotEmpty)
                _UploadStrip(
                  uploads: controller.uploads,
                  onDismiss: controller.dismissUpload,
                ),
              if (ecosystem != null && ecosystem.contains(controller.deviceId))
                _Composer(
                  controller: _composer,
                  focusNode: _inputFocus,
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

    if (messages.isEmpty) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: _EmptyTable(ecosystem: ecosystem),
        ),
      );
    }

    // The scroll viewport spans the full chat width so the scrollbar stays
    // on the far-right edge. Each row re-creates the centered 900px column
    // (16px side padding inside it) without changing the message layout.
    return RawScrollbar(
      controller: _scroll,
      thumbVisibility: true,
      interactive: true,
      thickness: 6,
      radius: const Radius.circular(99),
      crossAxisMargin: 2,
      mainAxisMargin: 2,
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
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
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 868),
                child: SizedBox(
                  width: double.infinity,
                  child: _MessageBubble(message: message),
                ),
              ),
            ),
          );
        },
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
        : controller.onlineMembers(ecosystem!);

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
            child: message.isFile
                ? _AttachmentCard(message: message)
                : Text(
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

IconData _fileIcon(FileCategory category) => switch (category) {
  FileCategory.document => Icons.description_rounded,
  FileCategory.image => Icons.image_rounded,
  FileCategory.video => Icons.movie_rounded,
  FileCategory.audio => Icons.audio_file_rounded,
  FileCategory.archive => Icons.folder_zip_rounded,
  FileCategory.code => Icons.code_rounded,
  FileCategory.other => Icons.insert_drive_file_rounded,
};

String _fileCategoryLabel(FileCategory category) => switch (category) {
  FileCategory.document => 'Document',
  FileCategory.image => 'Image',
  FileCategory.video => 'Video',
  FileCategory.audio => 'Audio',
  FileCategory.archive => 'Archive',
  FileCategory.code => 'Source file',
  FileCategory.other => 'File',
};

Color _fileColor(FileCategory category) => switch (category) {
  FileCategory.document => AmethystColors.amethystLight,
  FileCategory.image => AmethystColors.bloom,
  FileCategory.video => AmethystColors.glint,
  FileCategory.audio => AmethystColors.amethyst,
  FileCategory.archive => AmethystColors.warning,
  FileCategory.code => AmethystColors.glint,
  FileCategory.other => AmethystColors.amethystLight,
};

/// One shared file shown as a first-class message inside Amethyst Table.
class _AttachmentCard extends StatelessWidget {
  const _AttachmentCard({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final FileAttachment attachment = message.attachment!;
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final bool local = controller.hasLocalFile(
      message.ecosystemId,
      attachment.fileId,
    );
    final DownloadState? state = controller.downloadState(
      message.ecosystemId,
      attachment.fileId,
    );
    final DownloadPhase phase =
        state?.phase ?? (local ? DownloadPhase.completed : DownloadPhase.idle);
    final String typeLabel = attachment.extension.isEmpty
        ? _fileCategoryLabel(attachment.category)
        : '${attachment.extension.toUpperCase()} file';
    final Color iconColor = _fileColor(attachment.category);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openFile(context, controller, attachment),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: iconColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _fileIcon(attachment.category),
                      size: 21,
                      color: iconColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          attachment.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AmethystColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$typeLabel · ${Format.fileSize(attachment.size)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            fontSize: 10.5,
                            color: AmethystColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              if (!local && phase == DownloadPhase.downloading)
                _downloadProgress(context, controller, attachment, state)
              else if (!local && phase == DownloadPhase.failed)
                _downloadFailure(context, controller, attachment, state)
              else if (local)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 14,
                      color: AmethystColors.success,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Tooltip(
                        message: state?.savedPath ?? '',
                        child: Text(
                          message.mine
                              ? 'Shared · available on this device'
                              : state?.savedPath != null
                              ? 'Saved to downloads'
                              : 'Available on this device',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            fontSize: 10.5,
                            color: AmethystColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () =>
                        unawaited(_openFile(context, controller, attachment)),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: AmethystColors.amethystLight,
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text(
                      'Download & open',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the file directly: downloads it to Downloads first when needed,
  /// and asks for confirmation before launching a runnable file type.
  Future<void> _openFile(
    BuildContext context,
    EcosystemController controller,
    FileAttachment attachment,
  ) async {
    if (FileOpenService.isDangerous(attachment.name)) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext dialogContext) => AlertDialog(
          title: const Text('Open this file?'),
          content: Text(
            '${attachment.name} can run code or change this device. '
            'Open it only if you trust the sender.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Open anyway'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final String? error = await controller.openSharedFile(
      message.ecosystemId,
      attachment.fileId,
    );
    if (error != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Widget _downloadProgress(
    BuildContext context,
    EcosystemController controller,
    FileAttachment attachment,
    DownloadState? state,
  ) {
    final TextTheme text = Theme.of(context).textTheme;
    final int received = state?.receivedBytes ?? 0;
    final int total = state?.totalBytes ?? attachment.size;
    final int percent = state == null ? 0 : (state.progress * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$percent% · ${Format.fileSize(received)} of ${Format.fileSize(total)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: AmethystColors.textSecondary,
                ),
              ),
            ),
            TextButton(
              onPressed: () => unawaited(
                controller.cancelDownload(
                  message.ecosystemId,
                  attachment.fileId,
                ),
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: AmethystColors.textSecondary,
              ),
              child: const Text('Cancel', style: TextStyle(fontSize: 10.5)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: state?.progress ?? 0,
            minHeight: 4,
            backgroundColor: Colors.white.withValues(alpha: 0.08),
            color: AmethystColors.amethyst,
          ),
        ),
      ],
    );
  }

  Widget _downloadFailure(
    BuildContext context,
    EcosystemController controller,
    FileAttachment attachment,
    DownloadState? state,
  ) {
    final TextTheme text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(
                Icons.error_outline_rounded,
                size: 14,
                color: AmethystColors.warning,
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                state?.error ?? 'The download failed.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: AmethystColors.warning,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => unawaited(
              controller.downloadFile(message.ecosystemId, attachment.fileId),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: AmethystColors.amethystLight,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: const Text('Retry', style: TextStyle(fontSize: 11.5)),
          ),
        ),
      ],
    );
  }
}

/// Visual drop target shown over the conversation while files are dragged in.
class _DropOverlay extends StatelessWidget {
  const _DropOverlay({required this.ecosystemName});

  final String ecosystemName;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AmethystColors.amethyst.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: AmethystColors.amethystLight.withValues(alpha: 0.55),
          width: 1.5,
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.upload_file_rounded,
                size: 42,
                color: AmethystColors.amethystLight,
              ),
              const SizedBox(height: 12),
              Text(
                'Drop files to share in $ecosystemName',
                textAlign: TextAlign.center,
                style: text.titleMedium?.copyWith(fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                'Release to add them to this Amethyst Table.',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Progress and error feedback for local files being copied for sharing.
class _UploadStrip extends StatelessWidget {
  const _UploadStrip({required this.uploads, required this.onDismiss});

  final List<FileUploadState> uploads;
  final void Function(String id) onDismiss;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final List<FileUploadState> visible = uploads.length > 4
        ? uploads.sublist(uploads.length - 4)
        : uploads;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final FileUploadState upload in visible)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Icon(
                        upload.error != null
                            ? Icons.error_outline_rounded
                            : upload.done
                            ? Icons.check_circle_rounded
                            : Icons.upload_file_rounded,
                        size: 16,
                        color: upload.error != null
                            ? AmethystColors.warning
                            : upload.done
                            ? AmethystColors.success
                            : AmethystColors.amethystLight,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              upload.error != null
                                  ? '${upload.name}: ${upload.error}'
                                  : upload.done
                                  ? '${upload.name} · shared'
                                  : 'Sharing ${upload.name} · ${(upload.progress * 100).round()}%',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                fontSize: 11,
                                color: upload.error != null
                                    ? AmethystColors.warning
                                    : AmethystColors.textSecondary,
                              ),
                            ),
                            if (upload.error == null && !upload.done) ...[
                              const SizedBox(height: 3),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: LinearProgressIndicator(
                                  value: upload.progress,
                                  minHeight: 3,
                                  backgroundColor: Colors.white.withValues(
                                    alpha: 0.08,
                                  ),
                                  color: AmethystColors.amethyst,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: upload.error != null ? 'Dismiss' : 'Close',
                        onPressed: () => onDismiss(upload.id),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 15,
                          color: AmethystColors.textMuted,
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
  }
}

class _DeliveryIcon extends StatelessWidget {
  const _DeliveryIcon({required this.status});

  final MessageStatus status;

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      MessageStatus.queued || MessageStatus.sent => const Tooltip(
        message: 'Waiting for delivery',
        child: Icon(
          Icons.schedule_rounded,
          size: 11,
          color: AmethystColors.textMuted,
        ),
      ),
      MessageStatus.delivered => const Tooltip(
        message: 'Delivered',
        child: Icon(
          Icons.done_all_rounded,
          size: 12,
          color: AmethystColors.textMuted,
        ),
      ),
      MessageStatus.seen => const Tooltip(
        message: 'Seen',
        child: Icon(Icons.check_rounded, size: 12, color: AmethystColors.glint),
      ),
      MessageStatus.seenAll => const Tooltip(
        message: 'Seen by everyone',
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
    required this.focusNode,
    required this.ecosystemName,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String ecosystemName;
  final Future<void> Function() onSend;

  bool get _desktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;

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
              Expanded(child: _buildInput()),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Send',
                onPressed: () => unawaited(onSend()),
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

  Widget _buildInput() {
    final Widget field = TextField(
      controller: controller,
      focusNode: focusNode,
      minLines: 1,
      maxLines: 4,
      keyboardType: _desktop ? TextInputType.multiline : TextInputType.text,
      textInputAction: _desktop
          ? TextInputAction.newline
          : TextInputAction.send,
      // Keep focus in the field: the default Enter handling moves focus away.
      onEditingComplete: () {},
      onSubmitted: _desktop ? null : (_) => unawaited(onSend()),
      style: const TextStyle(fontSize: 13.5, color: AmethystColors.textPrimary),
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
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AmethystColors.amethyst),
        ),
      ),
    );
    if (!_desktop) return field;
    // Enter sends without moving focus. Shift+Enter is not mapped, so the
    // field inserts a newline as usual.
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): _SendMessageIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): _SendMessageIntent(),
        SingleActivator(LogicalKeyboardKey.enter, shift: true):
            _NewLineIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
            _NewLineIntent(),
      },
      child: Actions(
        actions: {
          _SendMessageIntent: CallbackAction<_SendMessageIntent>(
            onInvoke: (_) {
              unawaited(onSend());
              return null;
            },
          ),
          _NewLineIntent: CallbackAction<_NewLineIntent>(
            onInvoke: (_) {
              _insertNewLine();
              return null;
            },
          ),
        },
        child: field,
      ),
    );
  }

  /// Inserts a newline at the caret without moving focus.
  void _insertNewLine() {
    final TextEditingValue value = controller.value;
    final TextSelection selection = value.selection;
    final int start = selection.isValid ? selection.start : value.text.length;
    final int end = selection.isValid ? selection.end : value.text.length;
    controller.value = value.copyWith(
      text: value.text.replaceRange(start, end, '\n'),
      selection: TextSelection.collapsed(offset: start + 1),
      composing: TextRange.empty,
    );
  }
}
