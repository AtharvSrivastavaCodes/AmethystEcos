import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Where a notification click should take the user.
enum NotificationTarget {
  invitations,
  table,
  ecosystem,
  ecosystems,
  downloads,
  devices,
}

/// The kind of ecosystem activity that produced a notification.
///
/// Each category can be turned on or off in Settings without disabling the
/// underlying feature. The category also selects the Android notification
/// channel and the Linux notification hint.
enum NotificationCategory { messages, invitations, devices, files, ecosystem }

/// Whether the operating system currently lets the app show notifications.
enum NotificationPermission { granted, denied, unavailable, unknown }

/// One notification raised by the app.
///
/// The same object feeds the native system notification and the in-app
/// Amethyst toast, so both surfaces carry the same title, body and route.
class AppNotification {
  const AppNotification({
    required this.key,
    required this.title,
    required this.body,
    required this.target,
    this.category = NotificationCategory.ecosystem,
    this.ecosystemId,
    this.devices = const [],
    this.unique = true,
    this.cooldown = const Duration(seconds: 10),
  });

  /// Deduplication key. Unique events (messages, invitations, files) use an ID
  /// that never repeats; presence events use a per-peer key with a cooldown.
  final String key;
  final String title;
  final String body;
  final NotificationTarget target;
  final NotificationCategory category;
  final String? ecosystemId;
  final List<String> devices;

  /// When true the same key is never shown twice in this process.
  final bool unique;

  /// Used when [unique] is false: identical keys inside this window collapse.
  final Duration cooldown;

  Map<String, Object?> toRoute() => {
    'target': target.name,
    if (ecosystemId != null) 'ecosystemId': ecosystemId,
    'devices': devices,
  };

  static AppNotification? fromRoute(
    Map<String, Object?> route, {
    String title = 'Amethyst Ecos',
    String body = '',
  }) {
    final String? rawTarget = route['target'] as String?;
    if (rawTarget == null) return null;
    NotificationTarget? target;
    for (final NotificationTarget value in NotificationTarget.values) {
      if (value.name == rawTarget) target = value;
    }
    if (target == null) return null;
    final Object? eco = route['ecosystemId'];
    return AppNotification(
      key: 'route:${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      body: body,
      target: target,
      ecosystemId: eco is String ? eco : null,
    );
  }
}

/// Bridge to the native notification surfaces.
///
/// - Android: NotificationManager channels with a PendingIntent that opens the
///   right screen. Android 13+ asks for POST_NOTIFICATIONS.
/// - Windows: native tray icon and balloon through the runner channel.
/// - Linux: the desktop notification daemon (`org.freedesktop.Notifications`)
///   through the native runner, with `notify-send` as a fallback.
///
/// No cloud service is used. Notifications can only be generated while the
/// app process is running; see the README for this limitation.
class NotificationService {
  static const MethodChannel channel = MethodChannel(
    'io.amethystecos/notifications',
  );

  static void Function(Map<String, Object?>)? _onRoute;
  static bool _handlerInstalled = false;
  // Timestamp-based start avoids replacing notifications that survived a
  // process restart from the previous run.
  static int _nextId = (DateTime.now().millisecondsSinceEpoch % 1000000) * 1000;
  static const Duration _callTimeout = Duration(seconds: 3);

  /// Installs or updates the callback for notification clicks. The callback is
  /// replaced, never stacked, so repeated controller starts cannot duplicate
  /// or drop click events.
  static void listen(void Function(Map<String, Object?>) onRoute) {
    _onRoute = onRoute;
    if (_handlerInstalled) return;
    try {
      channel.setMethodCallHandler((MethodCall call) async {
        if (call.method != 'onNotificationRoute') return null;
        final Map<String, Object?>? route = _parseRoute(call.arguments);
        final void Function(Map<String, Object?>)? handler = _onRoute;
        if (route != null && handler != null) handler(route);
        return null;
      });
      _handlerInstalled = true;
    } on Object {
      // No platform binding (plain Dart tests): system routes stay silent.
    }
  }

  /// Returns the route of a notification that launched or resumed the app.
  static Future<Map<String, Object?>?> consumeInitialRoute() async {
    try {
      final Object? raw = await channel.invokeMethod<Object?>('consumeRoute');
      return _parseRoute(raw);
    } on Object {
      return null;
    }
  }

  static Map<String, Object?>? _parseRoute(Object? raw) {
    if (raw is Map) {
      return {
        for (final MapEntry<Object?, Object?> entry in raw.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    }
    if (raw is String && raw.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) {
          return {
            for (final MapEntry<Object?, Object?> entry in decoded.entries)
              if (entry.key is String) entry.key! as String: entry.value,
          };
        }
      } on Object {
        return null;
      }
    }
    return null;
  }

  /// Asks the platform for permission to post notifications.
  ///
  /// Android 13+ shows the system dialog. Other platforms answer immediately;
  /// Linux depends on the desktop notification daemon.
  static Future<bool> requestPermission() async {
    if (kIsWeb) return false;
    try {
      if (Platform.isAndroid) {
        final bool? granted = await channel
            .invokeMethod<bool>('requestPermission')
            .timeout(_callTimeout);
        return granted ?? false;
      }
      if (Platform.isLinux) {
        final Object? status = await channel
            .invokeMethod<Object?>('requestPermission')
            .timeout(_callTimeout);
        return _parseGranted(status) ?? false;
      }
      // Windows cannot confirm Focus Assist or system settings from here;
      // attempt delivery instead of claiming permission was verified.
      return true;
    } on Object {
      return false;
    }
  }

  /// Reports the current operating-system permission without prompting.
  static Future<NotificationPermission> permissionStatus() async {
    if (kIsWeb) return NotificationPermission.unavailable;
    try {
      final Object? status = await channel
          .invokeMethod<Object?>('getStatus')
          .timeout(_callTimeout);
      final bool? granted = _parseGranted(status);
      if (granted == null) return NotificationPermission.unknown;
      return granted
          ? NotificationPermission.granted
          : NotificationPermission.denied;
    } on MissingPluginException {
      return NotificationPermission.unavailable;
    } on Object {
      return NotificationPermission.unavailable;
    }
  }

  static bool? _parseGranted(Object? status) {
    if (status is bool) return status;
    if (status is Map) {
      final Object? granted = status['granted'];
      if (granted is bool) return granted;
    }
    return null;
  }

  /// Shows one native notification. Returns false when the platform surface
  /// is not available so the caller can rely on the in-app toast only.
  static Future<bool> show(AppNotification notification) async {
    if (kIsWeb) return false;
    final String route = jsonEncode(notification.toRoute());
    final String category = notification.category.name;
    try {
      if (Platform.isAndroid) {
        final bool? shown = await channel
            .invokeMethod<bool>('show', {
              'id': _nextId++,
              'title': notification.title,
              'body': notification.body,
              'route': route,
              'category': category,
            })
            .timeout(_callTimeout);
        return shown ?? false;
      }
      if (Platform.isWindows) {
        final bool? shown = await channel
            .invokeMethod<bool>('show', {
              'title': notification.title,
              'body': notification.body,
              'route': route,
              'category': category,
            })
            .timeout(_callTimeout);
        return shown ?? false;
      }
      if (Platform.isLinux) {
        try {
          final bool? shown = await channel
              .invokeMethod<bool>('show', {
                'title': notification.title,
                'body': notification.body,
                'route': route,
                'category': category,
              })
              .timeout(_callTimeout);
          if (shown != null) return shown;
        } on MissingPluginException {
          // Runner without the native notification channel: use notify-send.
          return await _showWithNotifySend(notification);
        }
        return false;
      }
    } on Object {
      return false;
    }
    return false;
  }

  static Future<bool> _showWithNotifySend(AppNotification notification) async {
    try {
      final ProcessResult result = await Process.run('notify-send', [
        '-a',
        'Amethyst Ecos',
        '-i',
        'amethystecos',
        notification.title,
        notification.body,
      ]).timeout(const Duration(seconds: 3));
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }
}
