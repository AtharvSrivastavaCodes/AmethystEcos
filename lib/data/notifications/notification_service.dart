import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Where a notification click should take the user.
enum NotificationTarget { invitations, table, ecosystem, downloads, devices }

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
    this.ecosystemId,
    this.devices = const [],
  });

  /// Deduplication key. The same key is not shown twice in a short window.
  final String key;
  final String title;
  final String body;
  final NotificationTarget target;
  final String? ecosystemId;
  final List<String> devices;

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
/// - Android: NotificationManager channel with a PendingIntent that opens the
///   right screen. Android 13+ asks for POST_NOTIFICATIONS.
/// - Windows: native tray notification through the runner channel.
/// - Linux: the desktop notification service through `notify-send`.
///
/// No cloud service is used. Notifications can only be generated while the
/// app process is running; see the README for this limitation.
class NotificationService {
  static const MethodChannel channel = MethodChannel(
    'io.amethystecos/notifications',
  );

  static bool _handlerInstalled = false;
  static int _nextId = 1;

  /// Installs the callback for notification clicks that arrive while running.
  static void listen(void Function(Map<String, Object?>) onRoute) {
    if (_handlerInstalled) return;
    try {
      channel.setMethodCallHandler((MethodCall call) async {
        if (call.method != 'onNotificationRoute') return null;
        final Map<String, Object?>? route = _parseRoute(call.arguments);
        if (route != null) onRoute(route);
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
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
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
    if (Platform.isAndroid) {
      try {
        final bool? granted = await channel.invokeMethod<bool>(
          'requestPermission',
        );
        return granted ?? false;
      } on MissingPluginException {
        return false;
      } on PlatformException {
        return false;
      } on Object {
        return false;
      }
    }
    return true;
  }

  /// Shows one native notification. Returns false when the platform surface
  /// is not available so the caller can rely on the in-app toast only.
  static Future<bool> show(AppNotification notification) async {
    if (kIsWeb) return false;
    if (Platform.isAndroid) {
      try {
        final bool? shown = await channel.invokeMethod<bool>('show', {
          'id': _nextId++,
          'title': notification.title,
          'body': notification.body,
          'route': jsonEncode(notification.toRoute()),
        });
        return shown ?? false;
      } on MissingPluginException {
        return false;
      } on PlatformException {
        return false;
      } on Object {
        return false;
      }
    }
    if (Platform.isWindows) {
      try {
        final bool? shown = await channel.invokeMethod<bool>('show', {
          'title': notification.title,
          'body': notification.body,
        });
        return shown ?? false;
      } on MissingPluginException {
        return false;
      } on PlatformException {
        return false;
      } on Object {
        return false;
      }
    }
    if (Platform.isLinux) {
      try {
        final ProcessResult result = await Process.run('notify-send', [
          '-a',
          'Amethyst Ecos',
          notification.title,
          notification.body,
        ]).timeout(const Duration(seconds: 3));
        return result.exitCode == 0;
      } on Object {
        return false;
      }
    }
    return false;
  }
}
