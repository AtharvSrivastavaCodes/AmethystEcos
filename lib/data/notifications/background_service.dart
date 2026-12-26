import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Native background-execution state reported by the runner or Android service.
class BackgroundStatus {
  const BackgroundStatus({
    this.supported = false,
    this.autoStart = false,
    this.backgroundActive = false,
    this.trayAvailable = false,
    this.foregroundService = false,
    this.message,
  });

  /// True when the platform can keep the app running after the UI is hidden.
  final bool supported;

  /// True when automatic startup at log-in is registered with the OS.
  final bool autoStart;

  /// True while background execution is active on this device.
  final bool backgroundActive;

  /// True when a desktop tray icon is available for reopening the window.
  final bool trayAvailable;

  /// True when Android's optional foreground service is running.
  final bool foregroundService;

  /// Optional platform message shown in Settings.
  final String? message;

  static BackgroundStatus fromMap(Object? raw) {
    if (raw is! Map) return const BackgroundStatus();
    return BackgroundStatus(
      supported: raw['supported'] is bool ? raw['supported'] as bool : false,
      autoStart: raw['autoStart'] is bool ? raw['autoStart'] as bool : false,
      backgroundActive: raw['backgroundActive'] is bool
          ? raw['backgroundActive'] as bool
          : false,
      trayAvailable: raw['trayAvailable'] is bool
          ? raw['trayAvailable'] as bool
          : false,
      foregroundService: raw['foregroundService'] is bool
          ? raw['foregroundService'] as bool
          : false,
      message: raw['message'] is String ? raw['message'] as String : null,
    );
  }
}

/// Platform bridge for background operation and the desktop tray.
///
/// - Linux: window-close interception, tray icon, XDG autostart file.
/// - Windows: window-close interception, tray icon, Registry autostart.
/// - Android: optional foreground service with a low-importance notification.
class BackgroundService {
  static const MethodChannel channel = MethodChannel(
    'io.amethystecos/background',
  );

  static Future<void> Function()? _onExitRequested;
  static bool _handlerInstalled = false;

  /// Installs the callback for the tray **Exit** action. The native side waits
  /// a short moment for this callback to flush state before it quits.
  static void listenExitRequested(Future<void> Function() onExit) {
    _onExitRequested = onExit;
    if (_handlerInstalled) return;
    try {
      channel.setMethodCallHandler((MethodCall call) async {
        if (call.method != 'onExitRequested') return null;
        final Future<void> Function()? handler = _onExitRequested;
        if (handler != null) await handler();
        return null;
      });
      _handlerInstalled = true;
    } on Object {
      // No platform binding: tray exit is handled natively.
    }
  }

  static Future<BackgroundStatus> status() async {
    if (kIsWeb) return const BackgroundStatus();
    try {
      final Object? raw = await channel.invokeMethod<Object?>('getStatus');
      return BackgroundStatus.fromMap(raw);
    } on Object {
      return const BackgroundStatus();
    }
  }

  /// Registers or removes automatic startup at OS log-in (Linux, Windows).
  /// Android has no supported automatic startup and returns false.
  static Future<bool> setAutoStart(bool enabled) async {
    if (kIsWeb) return false;
    try {
      final bool? ok = await channel.invokeMethod<bool>('setAutoStart', {
        'enabled': enabled,
      });
      return ok ?? false;
    } on Object {
      return false;
    }
  }

  /// Starts or stops Android's foreground service. Desktop platforms keep the
  /// process alive after hiding the window and ignore this call.
  static Future<bool> setBackgroundService(bool enabled) async {
    if (kIsWeb) return false;
    if (!Platform.isAndroid) return true;
    try {
      final bool? ok = await channel.invokeMethod<bool>(
        'setBackgroundService',
        {'enabled': enabled},
      );
      return ok ?? false;
    } on Object {
      return false;
    }
  }

  /// Updates the connection status shown in the desktop tray menu and tooltip.
  static Future<void> updateStatus(String text) async {
    if (kIsWeb) return;
    try {
      await channel.invokeMethod<void>('updateStatus', {'text': text});
    } on Object {
      // The tray is optional; ignore missing platforms.
    }
  }

  /// Asks the runner to show the main window again.
  static Future<void> showWindow() async {
    if (kIsWeb) return;
    try {
      await channel.invokeMethod<void>('showWindow');
    } on Object {
      // No native window (tests, web).
    }
  }

  /// Terminates the background process after state has been flushed.
  static Future<void> quit() async {
    if (kIsWeb) return;
    try {
      await channel.invokeMethod<void>('quit');
    } on Object {
      // Already exiting.
    }
  }
}
