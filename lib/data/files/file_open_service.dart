import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Opens a downloaded or shared file with the operating system's default app.
///
/// Android uses the native `io.amethystecos/file_open` channel (ACTION_VIEW
/// with a content URI or a granted FileProvider URI). Windows and Linux start
/// the platform opener (`cmd /c start` and `xdg-open`). The call never blocks
/// the UI isolate: desktop processes start detached and are not awaited.
class FileOpenService {
  static const MethodChannel channel = MethodChannel(
    'io.amethystecos/file_open',
  );

  /// Extensions that can run code or change the system. The UI asks for
  /// confirmation before opening one of these automatically.
  static const Set<String> dangerousExtensions = {
    'exe',
    'bat',
    'cmd',
    'com',
    'msi',
    'msp',
    'ps1',
    'psm1',
    'scr',
    'vbs',
    'vbe',
    'jar',
    'js',
    'jse',
    'wsf',
    'wsh',
    'apk',
    'sh',
    'bash',
    'zsh',
    'run',
    'appimage',
    'deb',
    'rpm',
    'dll',
    'so',
    'reg',
    'lnk',
    'hta',
    'cpl',
    'pif',
  };

  static String extensionOf(String fileName) {
    final int dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  static bool isDangerous(String fileName) =>
      dangerousExtensions.contains(extensionOf(fileName));

  /// Returns null on success, or a user-visible error message.
  static Future<String?> open(String path, {String? mimeType}) async {
    if (kIsWeb) return 'Opening files is not available in the web preview.';
    if (path.isEmpty) return 'The file location is not known.';
    if (Platform.isAndroid) {
      try {
        final String? error = await channel.invokeMethod<String>('open', {
          'path': path,
          'mimeType': mimeType,
        });
        if (error != null && error.isNotEmpty) return error;
        return null;
      } on MissingPluginException {
        return 'Opening files is not available in this build.';
      } on PlatformException catch (error) {
        return error.message ?? 'No application can open this file.';
      }
    }
    final File file = File(path);
    try {
      if (!await file.exists()) {
        return 'The downloaded file is no longer in Downloads.';
      }
    } on FileSystemException catch (error) {
      return 'Could not check the file: ${error.message}';
    }
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', [
          '/c',
          'start',
          '',
          path,
        ], mode: ProcessStartMode.detached);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [
          path,
        ], mode: ProcessStartMode.detached);
      } else if (Platform.isMacOS) {
        await Process.start('open', [path], mode: ProcessStartMode.detached);
      } else {
        return 'Opening files is not supported on this platform.';
      }
      return null;
    } on ProcessException catch (error) {
      return 'No application is available to open this file: ${error.message}';
    } on Object catch (error) {
      return 'Could not open the file: $error';
    }
  }
}
