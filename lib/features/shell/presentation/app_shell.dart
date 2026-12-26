import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../data/notifications/notification_service.dart';
import '../../../state/ecosystem_controller.dart';
import '../../devices/presentation/devices_page.dart';
import '../../ecosystems/presentation/ecosystem_navigation.dart';
import '../../ecosystems/presentation/ecosystems_page.dart';
import '../../ecosystems/presentation/share_target_sheet.dart';
import '../../invitations/presentation/invitations_page.dart';
import '../../settings/presentation/settings_page.dart';

/// Navigation destination of the shell.
class ShellDestination {
  const ShellDestination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const List<ShellDestination> shellDestinations = [
  ShellDestination('Ecosystems', Icons.diamond_outlined, Icons.diamond_rounded),
  ShellDestination(
    'Devices',
    Icons.devices_other_outlined,
    Icons.devices_other_rounded,
  ),
  ShellDestination(
    'Invitations',
    Icons.mark_email_unread_outlined,
    Icons.mark_email_unread_rounded,
  ),
  ShellDestination('Settings', Icons.tune_outlined, Icons.tune_rounded),
];

/// Responsive frame: a glass side rail on desktop, a glass bottom bar on
/// phones. Pages are swapped with a fade and slide.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  EcosystemController? _controller;
  bool _shareSheetOpen = false;
  bool _shareSheetScheduled = false;
  bool _routeScheduled = false;

  @override
  void initState() {
    super.initState();
    // Restore the last opened ecosystem workspace after a restart.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final EcosystemController controller = EcosystemScope.read(context);
      final String? last = controller.lastEcosystemId;
      if (last != null && controller.ecosystemById(last) != null) {
        openEcosystem(context, last);
      }
      _maybeShowShareSheet();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final EcosystemController controller = EcosystemScope.read(context);
    if (!identical(controller, _controller)) {
      _controller?.removeListener(_maybeShowShareSheet);
      _controller?.removeListener(_handlePendingRoute);
      _controller = controller;
      controller.addListener(_maybeShowShareSheet);
      controller.addListener(_handlePendingRoute);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_maybeShowShareSheet);
    _controller?.removeListener(_handlePendingRoute);
    super.dispose();
  }

  /// Navigates when a native or in-app notification was tapped.
  void _handlePendingRoute() {
    if (!mounted || _routeScheduled) return;
    final EcosystemController? controller = _controller;
    if (controller == null || !controller.ready || controller.needsOnboarding) {
      return;
    }
    final Map<String, Object?>? route = controller.takePendingRoute();
    if (route == null) return;
    _lastRequestedRoute = route;
    _routeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _routeScheduled = false;
      if (!mounted) return;
      final EcosystemController? active = _controller;
      if (active == null) return;
      _navigateForRoute(active);
    });
  }

  Map<String, Object?>? _lastRequestedRoute;

  void _navigateForRoute(EcosystemController controller) {
    final Map<String, Object?>? route = _lastRequestedRoute;
    _lastRequestedRoute = null;
    if (route == null) return;
    final String? target = route['target'] as String?;
    if (target == NotificationTarget.invitations.name) {
      _select(2);
      return;
    }
    if (target == NotificationTarget.devices.name) {
      _select(1);
      return;
    }
    if (target == NotificationTarget.downloads.name ||
        target == NotificationTarget.ecosystems.name) {
      _select(0);
      return;
    }
    final String? ecosystemId = route['ecosystemId'] as String?;
    if (ecosystemId == null || controller.ecosystemById(ecosystemId) == null) {
      return;
    }
    if (target == NotificationTarget.table.name) {
      unawaited(openAmethystTable(context, ecosystemId));
    } else if (target == NotificationTarget.ecosystem.name) {
      unawaited(openEcosystem(context, ecosystemId));
    }
  }

  /// Android share-sheet files wait here until the user picks an ecosystem.
  void _maybeShowShareSheet() {
    if (!mounted) return;
    final EcosystemController? controller = _controller;
    if (controller == null) return;
    if (!controller.ready ||
        controller.needsOnboarding ||
        controller.error != null ||
        controller.pendingSharedFiles.isEmpty ||
        _shareSheetOpen ||
        _shareSheetScheduled) {
      return;
    }
    _shareSheetScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _shareSheetScheduled = false;
      if (!mounted) return;
      final EcosystemController? active = _controller;
      if (active == null ||
          active.pendingSharedFiles.isEmpty ||
          _shareSheetOpen) {
        return;
      }
      _shareSheetOpen = true;
      try {
        await showShareTargetSheet(context);
      } finally {
        _shareSheetOpen = false;
      }
    });
  }

  void _select(int index) {
    if (index == _index) return;
    setState(() => _index = index);
  }

  Widget _pageFor(int index) {
    return switch (index) {
      0 => EcosystemsPage(onOpenDevices: () => _select(1)),
      1 => const DevicesPage(),
      2 => const InvitationsPage(),
      _ => const SettingsPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final bool wide = MediaQuery.sizeOf(context).width >= 900;
    final Duration switchDuration = controller.motionEnabled
        ? const Duration(milliseconds: 420)
        : Duration.zero;

    final AppNotification? banner = controller.bannerNotification;

    return AmethystBackdrop(
      animate: controller.motionEnabled,
      child: Stack(
        children: [
          Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              child: Row(
                children: [
                  if (wide) _SideRail(index: _index, onSelect: _select),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: switchDuration,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        final Animation<Offset> slide = Tween<Offset>(
                          begin: const Offset(0, 0.025),
                          end: Offset.zero,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(position: slide, child: child),
                        );
                      },
                      child: KeyedSubtree(
                        key: ValueKey<int>(_index),
                        child: _pageFor(_index),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: wide
                ? null
                : _BottomBar(index: _index, onSelect: _select),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: IgnorePointer(
                ignoring: banner == null,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: controller.motionEnabled
                        ? const Duration(milliseconds: 280)
                        : Duration.zero,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, -0.35),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: banner == null
                        ? const SizedBox.shrink(key: ValueKey('no-banner'))
                        : Padding(
                            key: ValueKey<String>(banner.key),
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: _NotificationToast(
                              notification: banner,
                              onTap: controller.openBannerNotification,
                              onDismiss: controller.dismissBannerNotification,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// In-app Amethyst toast that mirrors native system notifications.
class _NotificationToast extends StatelessWidget {
  const _NotificationToast({
    required this.notification,
    required this.onTap,
    required this.onDismiss,
  });

  final AppNotification notification;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Ink(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xF21E1735), Color(0xF2151027)],
              ),
              border: Border.all(
                color: AmethystColors.amethyst.withValues(alpha: 0.4),
              ),
              boxShadow: [
                BoxShadow(
                  color: AmethystColors.amethystDeep.withValues(alpha: 0.45),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              children: [
                const AmethystShard(size: 30),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        notification.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          fontSize: 13.5,
                          color: AmethystColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        notification.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          fontSize: 11.5,
                          color: AmethystColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  onPressed: onDismiss,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: AmethystColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SideRail extends StatelessWidget {
  const _SideRail({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 0, 18),
      child: SizedBox(
        width: 236,
        child: GlassPanel(
          padding: const EdgeInsets.fromLTRB(14, 22, 14, 18),
          borderRadius: 28,
          tint: AmethystColors.surface,
          blur: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    const AmethystShard(size: 36),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        AppInfo.name,
                        style: text.titleMedium?.copyWith(
                          fontSize: 17,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 30),
              for (int i = 0; i < shellDestinations.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _RailItem(
                    destination: shellDestinations[i],
                    selected: index == i,
                    onTap: () => onSelect(i),
                  ),
                ),
              const Spacer(),
              _NetworkMiniCard(
                online: controller.onlineCount,
                total: controller.devices.length,
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  'v${AppInfo.version} · ${AppInfo.build}',
                  style: text.bodySmall?.copyWith(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final ShellDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bool active = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: true,
        onFocusChange: (bool value) => setState(() => _focused = value),
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Semantics(
          button: true,
          selected: active,
          label: widget.destination.label,
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: active
                    ? AmethystColors.amethyst.withValues(alpha: 0.16)
                    : _hovered
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.transparent,
                border: Border.all(
                  color: active
                      ? AmethystColors.amethyst.withValues(alpha: 0.32)
                      : _focused
                      ? AmethystColors.amethyst.withValues(alpha: 0.45)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    active
                        ? widget.destination.selectedIcon
                        : widget.destination.icon,
                    size: 20,
                    color: active
                        ? AmethystColors.amethystLight
                        : AmethystColors.textSecondary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.destination.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active
                            ? AmethystColors.textPrimary
                            : AmethystColors.textSecondary,
                      ),
                    ),
                  ),
                  if (widget.destination.label == 'Invitations')
                    _InvitationBadge(
                      count: EcosystemScope.of(context).pendingInvitationCount,
                    ),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: active ? 1 : 0,
                    child: Container(
                      width: 4,
                      height: 16,
                      decoration: BoxDecoration(
                        color: AmethystColors.amethyst,
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: [
                          BoxShadow(
                            color: AmethystColors.amethyst.withValues(
                              alpha: 0.8,
                            ),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NetworkMiniCard extends StatelessWidget {
  const _NetworkMiniCard({required this.online, required this.total});

  final int online;
  final int total;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AmethystColors.amethyst.withValues(alpha: 0.18),
            AmethystColors.bloom.withValues(alpha: 0.06),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.wifi_tethering_rounded,
            size: 18,
            color: AmethystColors.amethystLight,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Local network',
                  style: text.bodySmall?.copyWith(
                    fontSize: 12,
                    color: AmethystColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '$online of $total devices online',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(fontSize: 10.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Small count shown next to the invitations destination.
class _InvitationBadge extends StatelessWidget {
  const _InvitationBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: AmethystColors.bloom,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: AmethystColors.bloom.withValues(alpha: 0.5),
            blurRadius: 8,
          ),
        ],
      ),
      child: Text(
        '$count',
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: Color(0xFF210A2A),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AmethystColors.surface.withValues(alpha: 0.92),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (int i = 0; i < shellDestinations.length; i++)
              _BottomItem(
                destination: shellDestinations[i],
                selected: index == i,
                onTap: () => onSelect(i),
              ),
          ],
        ),
      ),
    );
  }
}

class _BottomItem extends StatefulWidget {
  const _BottomItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final ShellDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_BottomItem> createState() => _BottomItemState();
}

class _BottomItemState extends State<_BottomItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ShellDestination destination = widget.destination;
    final bool selected = widget.selected;
    final int pending = destination.label == 'Invitations'
        ? EcosystemScope.of(context).pendingInvitationCount
        : 0;

    return Expanded(
      child: Focus(
        canRequestFocus: true,
        onFocusChange: (bool value) => setState(() => _focused = value),
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Semantics(
          button: true,
          selected: selected,
          label: destination.label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: selected
                            ? AmethystColors.amethyst.withValues(alpha: 0.18)
                            : Colors.transparent,
                        border: Border.all(
                          color: _focused
                              ? AmethystColors.amethyst.withValues(alpha: 0.55)
                              : Colors.transparent,
                        ),
                      ),
                      child: Icon(
                        selected ? destination.selectedIcon : destination.icon,
                        size: 21,
                        color: selected
                            ? AmethystColors.amethystLight
                            : AmethystColors.textMuted,
                      ),
                    ),
                    if (pending > 0)
                      Positioned(
                        right: -4,
                        top: -4,
                        child: _InvitationBadge(count: pending),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  destination.label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? AmethystColors.textPrimary
                        : AmethystColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
