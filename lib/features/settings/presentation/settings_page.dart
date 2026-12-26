import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_info.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/notifications/background_service.dart';
import '../../../data/notifications/notification_service.dart';
import '../../../shared/widgets/amethyst_backdrop.dart';
import '../../../shared/widgets/branding/amethyst_shard.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../../shared/widgets/glow_button.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/prompt_dialog.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/status_chip.dart';
import '../../../state/ecosystem_controller.dart';
import '../../splash/presentation/welcome_page.dart';

/// App preferences, local identity and build information.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final EcosystemController controller = EcosystemScope.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final String deviceId = controller.deviceId;
    final String shortId = deviceId.length <= 12
        ? deviceId
        : '${deviceId.substring(0, 8)}…${deviceId.substring(deviceId.length - 4)}';

    return PageLayout(
      maxWidth: 900,
      header: const SectionHeader(
        eyebrow: 'Preferences',
        title: 'Settings',
        subtitle: 'How this device appears to others and how the app behaves.',
      ),
      children: [
        GlassPanel(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          borderRadius: 24,
          child: Column(
            children: [
              _SettingsToggle(
                icon: Icons.radar_rounded,
                title: 'Scan on open',
                subtitle:
                    'Look for nearby devices when the Devices tab is shown.',
                value: controller.autoScan,
                onChanged: controller.setAutoScan,
              ),
              const Divider(),
              _SettingsToggle(
                icon: Icons.animation_rounded,
                title: 'Motion and animations',
                subtitle: 'Drifting backdrop, orbit rings and pulses.',
                value: controller.motionEnabled,
                onChanged: controller.setMotionEnabled,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _NotificationPreferencesPanel(controller: controller),
        const SizedBox(height: 18),
        _BackgroundPanel(controller: controller),
        const SizedBox(height: 18),
        GlassPanel(
          padding: const EdgeInsets.all(20),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.fingerprint_rounded,
                    size: 17,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'This device',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 10),
                  StatusChip(
                    label: controller.isScanning ? 'Discovering' : 'Ready',
                    color: controller.isScanning
                        ? AmethystColors.glint
                        : AmethystColors.success,
                    pulse: controller.isScanning,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _InfoRow(
                      label: 'Name',
                      value: controller.deviceName,
                    ),
                  ),
                  TextButton(
                    onPressed: () => _renameDevice(context, controller),
                    child: const Text('Rename'),
                  ),
                ],
              ),
              _InfoRow(
                label: 'Platform',
                value: controller.devicePlatform.label,
              ),
              _InfoRow(
                label: 'System',
                value: controller.identity?.osVersion ?? 'Unknown',
              ),
              _InfoRow(label: 'Identity', value: shortId),
              _InfoRow(
                label: 'Listening port',
                value: controller.listenPort?.toString() ?? 'Not listening',
              ),
              const SizedBox(height: 2),
              Text(
                'Your Ed25519 identity is created once and stored on this device. '
                'Only its public half is shared over the local network; it is '
                'never uploaded anywhere. Changing networks does not change it.',
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GlassPanel(
          padding: const EdgeInsets.all(20),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.lan_rounded,
                    size: 17,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Local network',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: controller.refreshNetwork,
                    child: const Text('Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    (controller.network?.wifi.connected ?? false)
                        ? Icons.wifi_rounded
                        : Icons.wifi_off_rounded,
                    size: 16,
                    color: AmethystColors.amethystLight,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      controller.network?.wifi.label ?? 'Checking Wi-Fi…',
                      style: text.bodySmall?.copyWith(
                        fontSize: 12.5,
                        color: AmethystColors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if ((controller.network?.wifi.needsPermission ?? false) ||
                      (controller.network?.wifi.message?.toLowerCase().contains(
                            'location',
                          ) ??
                          false))
                    TextButton(
                      onPressed: controller.requestWifiAccess,
                      child: const Text('Allow'),
                    ),
                ],
              ),
              if (controller.network?.wifi.message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 4),
                  child: Text(
                    controller.network!.wifi.message!,
                    style: text.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              if ((controller.network?.wifi.interfaceName ?? '').isNotEmpty ||
                  (controller.network?.wifi.signalPercent ?? -1) >= 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    [
                      if ((controller.network?.wifi.interfaceName ?? '')
                          .isNotEmpty)
                        controller.network!.wifi.interfaceName!,
                      if ((controller.network?.wifi.signalPercent ?? -1) >= 0)
                        '${controller.network!.wifi.signalPercent}% signal',
                    ].join(' · '),
                    style: text.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                controller.network?.summary ?? 'Checking interfaces…',
                style: text.bodySmall?.copyWith(
                  fontSize: 12.5,
                  color: AmethystColors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              if (controller.network?.error != null)
                Text(
                  controller.network!.error!,
                  style: text.bodySmall?.copyWith(fontSize: 11.5),
                )
              else
                for (final interface
                    in controller.network?.interfaces ?? const [])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${interface.name} · ${interface.label}',
                      style: text.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  ),
              const SizedBox(height: 4),
              Text(
                'Interface names and addresses come from the operating system. '
                'Wi-Fi state and network name come from the platform network '
                'service. Your identity never depends on the Wi-Fi name.',
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GlassPanel(
          padding: const EdgeInsets.all(22),
          borderRadius: 24,
          child: Column(
            children: [
              Row(
                children: [
                  const AmethystShard(size: 54),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(AppInfo.name, style: text.titleLarge),
                        const SizedBox(height: 4),
                        Text(
                          AppInfo.tagline,
                          style: text.bodyMedium?.copyWith(
                            fontSize: 12.5,
                            color: AmethystColors.amethystLight,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _InfoRow(
                label: 'Version',
                value: '${AppInfo.version} (build ${AppInfo.build})',
              ),
              _InfoRow(label: 'Running on', value: currentPlatform().label),
              _InfoRow(label: 'Packages', value: distributionTargets),
              const SizedBox(height: 6),
              Text(
                AppInfo.philosophy,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Local first: ecosystems, invitations and Amethyst Table history '
                'live on this device. No account, no cloud.',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(fontSize: 11),
              ),
              const SizedBox(height: 14),
              GlowButton(
                label: 'Replay welcome',
                icon: Icons.auto_awesome_rounded,
                variant: GlowButtonVariant.ghost,
                compact: true,
                onPressed: () => _openWelcome(context),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Notification master switch, operating-system permission guidance and
/// per-category controls. Turning a category off never disables the feature.
class _NotificationPreferencesPanel extends StatelessWidget {
  const _NotificationPreferencesPanel({required this.controller});

  final EcosystemController controller;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final bool enabled = controller.notificationsEnabled;
    final NotificationPermission permission = controller.notificationPermission;
    final bool denied = permission == NotificationPermission.denied;
    final bool unavailable = permission == NotificationPermission.unavailable;
    final bool web = currentPlatform() == AppPlatform.web;

    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_active_outlined,
                size: 17,
                color: AmethystColors.amethystLight,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Notifications',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium,
                ),
              ),
              const SizedBox(width: 10),
              StatusChip(
                label: !enabled
                    ? 'Off'
                    : denied
                    ? 'Blocked by system'
                    : unavailable
                    ? 'Unavailable'
                    : permission == NotificationPermission.granted
                    ? 'Enabled'
                    : permission == NotificationPermission.unknown && !web
                    ? 'Not verified'
                    : 'Checking',
                color: !enabled
                    ? AmethystColors.textMuted
                    : denied
                    ? AmethystColors.warning
                    : unavailable
                    ? AmethystColors.warning
                    : permission == NotificationPermission.unknown && !web
                    ? AmethystColors.textMuted
                    : AmethystColors.success,
              ),
            ],
          ),
          const SizedBox(height: 4),
          _SettingsToggle(
            icon: Icons.notifications_rounded,
            title: 'Notifications',
            subtitle:
                'Show native system notifications and in-app banners for '
                'ecosystem activity.',
            value: enabled,
            onChanged: controller.setNotificationsEnabled,
          ),
          if (enabled && denied)
            _PermissionWarning(
              message:
                  'The operating system has blocked notifications for Amethyst '
                  'Ecos. Enabling this switch cannot override that block. '
                  'Allow notifications for Amethyst Ecos in system settings to '
                  'receive them. In-app banners still work.',
              actionLabel: 'Check again',
              onAction: controller.refreshNotificationPermission,
            )
          else if (enabled && unavailable && !web)
            _PermissionWarning(
              message:
                  'This system has no usable notification service right now, '
                  'for example because no desktop notification daemon is '
                  'running. In-app banners still work. Notifications start '
                  'working again when the service is available.',
              actionLabel: 'Check again',
              onAction: controller.refreshNotificationPermission,
            )
          else if (enabled &&
              permission == NotificationPermission.unknown &&
              !web)
            _PermissionWarning(
              message:
                  'This system does not report whether notifications are '
                  'allowed, for example because Focus Assist or a system '
                  'setting controls them. Amethyst Ecos still tries to show '
                  'notifications; check system notification settings if they '
                  'do not appear. In-app banners still work.',
              actionLabel: 'Check again',
              onAction: controller.refreshNotificationPermission,
            ),
          const Divider(height: 26),
          Text(
            'Notification categories',
            style: text.titleSmall?.copyWith(
              fontSize: 13.5,
              color: AmethystColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          for (final _CategoryRow row in _categoryRows)
            _SettingsToggle(
              icon: row.icon,
              title: row.title,
              subtitle: row.subtitle,
              value: controller.notificationCategoryEnabled(row.category),
              onChanged: (bool value) =>
                  controller.setNotificationCategory(row.category, value),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 8),
            child: Text(
              'Turning a category off only stops its notifications. Messages, '
              'invitations, files and ecosystem state still update normally.',
              style: text.bodySmall?.copyWith(fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryRow {
  const _CategoryRow(this.category, this.icon, this.title, this.subtitle);

  final NotificationCategory category;
  final IconData icon;
  final String title;
  final String subtitle;
}

const List<_CategoryRow> _categoryRows = [
  _CategoryRow(
    NotificationCategory.messages,
    Icons.chat_bubble_outline_rounded,
    'Messages',
    'New messages in an Amethyst Table that is not open.',
  ),
  _CategoryRow(
    NotificationCategory.invitations,
    Icons.mark_email_unread_outlined,
    'Ecosystem invitations',
    'New, accepted, declined, cancelled and expired invitations.',
  ),
  _CategoryRow(
    NotificationCategory.devices,
    Icons.devices_other_outlined,
    'Device activity',
    'Ecosystem devices connecting, disconnecting and becoming unavailable.',
  ),
  _CategoryRow(
    NotificationCategory.files,
    Icons.folder_shared_outlined,
    'File sharing',
    'Shared files, started transfers, completed downloads and failures.',
  ),
  _CategoryRow(
    NotificationCategory.ecosystem,
    Icons.diversity_3_rounded,
    'Ecosystem activity',
    'Members joining or leaving, removal and ecosystem deletion.',
  ),
];

class _PermissionWarning extends StatelessWidget {
  const _PermissionWarning({
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final String message;
  final String actionLabel;
  final Future<void> Function() onAction;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: AmethystColors.warning.withValues(alpha: 0.10),
        border: Border.all(
          color: AmethystColors.warning.withValues(alpha: 0.30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: text.bodySmall?.copyWith(fontSize: 11.8, height: 1.4),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => onAction(),
              child: Text(actionLabel),
            ),
          ),
        ],
      ),
    );
  }
}

/// Background mode, automatic startup and platform-specific behaviour.
class _BackgroundPanel extends StatelessWidget {
  const _BackgroundPanel({required this.controller});

  final EcosystemController controller;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final AppPlatform platform = currentPlatform();
    final bool android = platform == AppPlatform.android;
    final bool desktop =
        platform == AppPlatform.linux ||
        platform == AppPlatform.windows ||
        platform == AppPlatform.macos;
    final bool web = platform == AppPlatform.web;
    final BackgroundStatus status = controller.backgroundStatus;
    final bool autoStart = controller.backgroundAutoStart;
    final bool active = android
        ? status.foregroundService || autoStart
        : status.backgroundActive || desktop;

    final String toggleTitle = android
        ? 'Keep running in the background'
        : 'Start automatically when I log in';
    final String toggleSubtitle = android
        ? 'Use a small ongoing notification so Android keeps the local '
              'network connection active while you use other apps.'
        : 'Launch Amethyst Ecos in the background when you sign in to this '
              'computer.';

    final String closeBehaviour = android
        ? 'When you press Home or switch apps, Amethyst Ecos keeps processing '
              'messages, invitations, devices and files while Android allows '
              'it. A force-stop or severe battery saver always stops it.'
        : web
        ? 'Background execution is not available in the web preview.'
        : 'Closing the window hides Amethyst Ecos to the system tray. The '
              'app keeps running in the background, preserves its network '
              'connections and continues to receive events. Reopen it from '
              'the tray icon, or choose Exit in the tray menu to stop it '
              'completely.';

    final String guidance = android
        ? 'Allow notifications so messages and the background status are '
              'visible. Some manufacturers add extra battery restrictions; set '
              'Amethyst Ecos to unrestricted if you need it to stay active.'
        : platform == AppPlatform.linux
        ? 'Automatic startup uses an XDG autostart entry in '
              '~/.config/autostart. Notifications and the tray icon need a '
              'desktop notification service and a system tray on your desktop.'
        : platform == AppPlatform.windows
        ? 'Automatic startup adds Amethyst Ecos to your user startup apps. '
              'You can also manage it in Task Manager → Startup apps. '
              'Windows may ask you to allow notifications in system settings.'
        : 'Platform-specific background controls are not available here.';

    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.power_settings_new_rounded,
                size: 17,
                color: AmethystColors.amethystLight,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Background Mode',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium,
                ),
              ),
              const SizedBox(width: 10),
              StatusChip(
                label: web
                    ? 'Unavailable'
                    : active
                    ? 'Background active'
                    : 'Not active',
                color: web
                    ? AmethystColors.textMuted
                    : active
                    ? AmethystColors.success
                    : AmethystColors.warning,
                pulse: active && !web,
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (!web)
            _SettingsToggle(
              icon: Icons.autorenew_rounded,
              title: toggleTitle,
              subtitle: toggleSubtitle,
              value: autoStart,
              onChanged: controller.setBackgroundAutoStart,
            ),
          if (desktop && status.trayAvailable == false && !web)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'The system tray is not available in this desktop session. '
                'Closing the window still keeps Amethyst Ecos running; '
                'relaunch the app to show it again.',
                style: text.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ),
          const SizedBox(height: 2),
          Text(
            closeBehaviour,
            style: text.bodySmall?.copyWith(fontSize: 11.8, height: 1.4),
          ),
          const SizedBox(height: 8),
          Text(guidance, style: text.bodySmall?.copyWith(fontSize: 11.5)),
          if (!web)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: controller.refreshBackgroundStatus,
                child: const Text('Refresh status'),
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsToggle extends StatelessWidget {
  const _SettingsToggle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: AmethystColors.amethyst.withValues(alpha: 0.16),
            ),
            child: Icon(icon, size: 18, color: AmethystColors.amethystLight),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: text.titleSmall?.copyWith(
                    fontSize: 14,
                    color: AmethystColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: text.bodySmall?.copyWith(fontSize: 11.5)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

Future<void> _openWelcome(BuildContext context) {
  final bool animate = EcosystemScope.read(context).motionEnabled;
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext routeContext) => AmethystBackdrop(
        animate: animate,
        child: WelcomePage(
          isReplay: true,
          onComplete: () => Navigator.of(routeContext).maybePop(),
        ),
      ),
    ),
  );
}

Future<void> _renameDevice(
  BuildContext context,
  EcosystemController controller,
) async {
  final String? name = await showPromptDialog(
    context,
    title: 'Rename this device',
    initialValue: controller.deviceName,
    labelText: 'Device name',
    helperText: 'The device ID and keys do not change.',
    maxLength: 40,
  );
  if (name != null) await controller.renameDevice(name);
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: text.bodySmall?.copyWith(fontSize: 12.5)),
          ),
          Expanded(
            child: Text(
              value,
              style: text.bodySmall?.copyWith(
                fontSize: 12.5,
                color: AmethystColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
