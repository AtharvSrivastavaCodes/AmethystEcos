import 'dart:async';

import 'package:flutter/services.dart';

/// One file received from Android's native share sheet.
///
/// The native side already copied the content URI into the app cache, so the
/// original provider permission is no longer needed.
class IncomingShareFile {
  const IncomingShareFile({
    required this.path,
    required this.name,
    this.mimeType,
  });

  final String path;
  final String name;
  final String? mimeType;

  Map<String, Object?> toJson() => {
    'path': path,
    'name': name,
    'mimeType': mimeType,
  };
}

/// Bridge to the Android share-sheet receiver in `MainActivity`.
///
/// On other platforms the channel has no handler and every call returns an
/// empty list, so the same controller code is safe everywhere.
class IncomingShareService {
  static const MethodChannel channel = MethodChannel('io.amethystecos/share');

  static bool _handlerInstalled = false;

  /// Installs the callback for files that arrive while the app is running.
  static void listen(void Function(List<IncomingShareFile>) onFiles) {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    channel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'onSharedFiles') return null;
      // The native side keeps incoming files in one pending list. Reading and
      // clearing it here means a notification and a cold start never deliver
      // the same file twice.
      final List<IncomingShareFile> files = await consumePending();
      if (files.isNotEmpty) onFiles(files);
      return null;
    });
  }

  /// Returns files that started the app from the share sheet, then clears the
  /// native pending list so the same file is not shared twice.
  static Future<List<IncomingShareFile>> consumePending() async {
    try {
      final Object? raw = await channel.invokeMethod<Object?>(
        'consumeSharedFiles',
      );
      return parseList(raw);
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  /// Parses the list sent by the native side and drops malformed entries.
  static List<IncomingShareFile> parseList(Object? raw) {
    if (raw is! List) return const [];
    final List<IncomingShareFile> files = [];
    for (final Object? item in raw) {
      if (item is! Map) continue;
      final Object? path = item['path'];
      final Object? name = item['name'];
      final Object? mime = item['mimeType'];
      if (path is! String || path.isEmpty || name is! String) continue;
      files.add(
        IncomingShareFile(
          path: path,
          name: name,
          mimeType: mime is String && mime.isNotEmpty ? mime : null,
        ),
      );
    }
    return files;
  }
}
