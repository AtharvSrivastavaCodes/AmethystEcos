import 'dart:async';
import 'dart:collection';

import 'notification_service.dart';

/// Central notification pipeline.
///
/// Every application event passes through this engine. It separates event
/// deduplication, category filtering, permission state, the in-app toast and
/// the platform delivery queue. Underlying application state is always
/// updated by the caller before an event reaches this engine, so a failed or
/// suppressed notification never loses an invitation, message or file.
///
/// Delivery never throws to the caller. Failures are retried a bounded number
/// of times and then dropped, while the in-app state stays correct.
class NotificationEngine {
  NotificationEngine({
    Future<bool> Function(AppNotification notification)? transport,
    this.onEvent,
    this.retryDelay = const Duration(seconds: 2),
    this.maxAttempts = 2,
    this.deliveryTimeout = const Duration(seconds: 3),
    DateTime Function()? now,
  }) : _transport = transport ?? NotificationService.show,
       _now = now ?? DateTime.now;

  final Future<bool> Function(AppNotification notification) _transport;

  /// Called for each accepted event so the shell can show the in-app toast.
  void Function(AppNotification notification)? onEvent;

  /// Called when the platform permission state changes.
  void Function(NotificationPermission permission)? onPermissionChanged;

  final Duration retryDelay;
  final int maxAttempts;

  /// Upper bound for one native notification call. A stalled platform call
  /// must never block later notifications.
  final Duration deliveryTimeout;
  final DateTime Function() _now;

  /// Master switch from Settings.
  bool enabled = false;

  /// Per-category switches from Settings. Missing categories default to on.
  final Map<NotificationCategory, bool> categories = {
    for (final NotificationCategory category in NotificationCategory.values)
      category: true,
  };

  /// True while the application window is focused and visible.
  bool foreground = true;

  /// Last known operating-system permission.
  NotificationPermission permission = NotificationPermission.unknown;

  /// True when native delivery is currently usable.
  bool get nativeAvailable =>
      permission != NotificationPermission.denied &&
      permission != NotificationPermission.unavailable;

  final Map<String, DateTime> _lastShownAt = {};
  final LinkedHashSet<String> _uniqueKeys = LinkedHashSet<String>();
  bool _disposed = false;

  static const int _maxUniqueKeys = 1000;

  bool categoryEnabled(NotificationCategory category) =>
      categories[category] ?? true;

  bool isEventEnabled(AppNotification notification) =>
      !_disposed && enabled && categoryEnabled(notification.category);

  /// Returns true when [notification] should be delivered now. Records the
  /// event so a duplicate frame or reconnect cannot raise it again.
  bool _claim(AppNotification notification) {
    final DateTime now = _now();
    if (notification.unique) {
      if (_uniqueKeys.contains(notification.key)) return false;
      _uniqueKeys.add(notification.key);
      while (_uniqueKeys.length > _maxUniqueKeys) {
        _uniqueKeys.remove(_uniqueKeys.first);
      }
      return true;
    }
    final DateTime? last = _lastShownAt[notification.key];
    if (last != null && now.difference(last) < notification.cooldown) {
      return false;
    }
    _lastShownAt.removeWhere(
      (_, DateTime time) => now.difference(time) > const Duration(minutes: 2),
    );
    _lastShownAt[notification.key] = now;
    return true;
  }

  /// Updates the permission state and notifies listeners when it changed.
  void setPermission(NotificationPermission value) {
    if (permission == value) return;
    permission = value;
    if (!_disposed) onPermissionChanged?.call(value);
  }

  /// Emits one notification. Safe to call from anywhere; it never throws.
  void emit(AppNotification notification) {
    if (!isEventEnabled(notification)) return;
    if (!_claim(notification)) return;
    try {
      onEvent?.call(notification);
    } on Object {
      // The in-app toast is optional; never break event handling.
    }
    if (!nativeAvailable) return;
    // Deliver independently with a bounded timeout. One slow or failed
    // platform call cannot head-of-line block unrelated notifications.
    unawaited(_deliver(notification));
  }

  Future<void> _deliver(AppNotification notification) async {
    if (_disposed) return;
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      if (_disposed) return;
      if (permission == NotificationPermission.denied ||
          permission == NotificationPermission.unavailable) {
        return;
      }
      bool ok = false;
      try {
        ok = await _transport(notification).timeout(deliveryTimeout);
      } on Object {
        ok = false;
      }
      if (ok || attempt >= maxAttempts) return;
      await Future<void>.delayed(retryDelay);
    }
  }

  void dispose() {
    _disposed = true;
    onEvent = null;
    onPermissionChanged = null;
  }
}
