import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/file_attachment.dart';
import 'file_transfer_service.dart';

/// Resolves the operating system's standard Downloads location and writes
/// received files there safely.
///
/// - Android: the public Downloads collection. On Android 10+ files are
///   inserted through MediaStore by the native `io.amethystecos/storage`
///   channel, so they are visible in the system file manager without a storage
///   permission. Older versions write to the public Downloads directory.
/// - Windows: the current user's Downloads known folder
///   (`path_provider` -> `FOLDERID_Downloads`), with a profile fallback.
/// - Linux: `~/Downloads` from the XDG user directories, with `HOME` fallback.
///
/// The service never falls back to an application-private directory on
/// Android. It throws [FileTransferException] so the UI can show a clear error.
class DownloadLocationService {
  static const MethodChannel storageChannel = MethodChannel(
    'io.amethystecos/storage',
  );

  static Future<Directory> resolve({Directory? override}) async {
    if (override != null) {
      await override.create(recursive: true);
      return override;
    }
    if (kIsWeb) {
      throw const FileTransferException(
        'Downloads are not available in the web preview.',
      );
    }
    if (Platform.isAndroid) {
      String? path;
      try {
        path = await storageChannel.invokeMethod<String>('downloadsPath');
      } on MissingPluginException {
        path = null;
      } on PlatformException catch (error) {
        throw FileTransferException(
          'Could not open the Android Downloads folder: ${error.message}',
        );
      }
      if (path == null || path.isEmpty) {
        throw const FileTransferException(
          'The Android Downloads folder is not available on this device.',
        );
      }
      final Directory dir = Directory(path);
      try {
        await dir.create(recursive: true);
      } on FileSystemException catch (error) {
        throw FileTransferException(
          'Could not open the Downloads folder: ${error.message}',
        );
      }
      return dir;
    }
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      Directory? resolved;
      try {
        resolved = await getDownloadsDirectory();
      } on Object {
        resolved = null;
      }
      if (resolved == null || resolved.path.isEmpty) {
        final String? home =
            Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
        if (home != null && home.isNotEmpty) {
          resolved = Directory('$home${Platform.pathSeparator}Downloads');
        }
      }
      if (resolved == null || resolved.path.isEmpty) {
        throw const FileTransferException(
          'The Downloads folder could not be found on this device.',
        );
      }
      try {
        await resolved.create(recursive: true);
      } on FileSystemException catch (error) {
        throw FileTransferException(
          'Could not open the Downloads folder: ${error.message}',
        );
      }
      return resolved;
    }
    throw const FileTransferException(
      'Downloads are not supported on this platform.',
    );
  }

  /// Picks a path inside [directory] that does not overwrite an existing file.
  ///
  /// The returned file is not created yet. The caller reserves it with a temp
  /// file rename so a partial download never appears as a finished file.
  static Future<File> uniqueTarget(Directory directory, String fileName) async {
    final String safeName = sanitizeFileName(fileName);
    final int dot = safeName.lastIndexOf('.');
    final String base = dot > 0 ? safeName.substring(0, dot) : safeName;
    final String extension = dot > 0 ? safeName.substring(dot) : '';
    File destination = File(
      '${directory.path}${Platform.pathSeparator}$safeName',
    );
    int counter = 1;
    while (await destination.exists()) {
      destination = File(
        '${directory.path}${Platform.pathSeparator}$base ($counter)$extension',
      );
      counter++;
    }
    return destination;
  }

  /// Streams [source] into a temporary file beside the final path, then
  /// renames it into place. Existing user files are never overwritten.
  static Future<File> writeUniqueFile({
    required Directory directory,
    required String fileName,
    required Stream<List<int>> source,
  }) async {
    await directory.create(recursive: true);
    // Reserve the final name before streaming, so two callers cannot pick the
    // same name at the same time.
    File destination = await uniqueTarget(directory, fileName);
    final String separator = Platform.pathSeparator;
    final File temp = File(
      '${directory.path}$separator.amethyst-${DateTime.now().microsecondsSinceEpoch}.part',
    );
    final IOSink out = temp.openWrite();
    try {
      await out.addStream(source);
      await out.flush();
      await out.close();
    } on Object {
      try {
        await out.close();
      } on Object {
        // Already closed.
      }
      await _deleteQuietly(temp);
      rethrow;
    }
    try {
      // Rename does not overwrite on desktop platforms when the target exists.
      if (await destination.exists()) {
        destination = await uniqueTarget(directory, fileName);
      }
      return await temp.rename(destination.path);
    } on FileSystemException {
      // A race created the same name between the check and the rename.
      destination = await uniqueTarget(directory, fileName);
      return temp.rename(destination.path);
    }
  }

  /// Saves [source] through Android's MediaStore into the public Downloads
  /// collection and returns the saved content URI. Only used on Android.
  static Future<String> saveToAndroidDownloads({
    required String sourcePath,
    required String fileName,
    String? mimeType,
  }) async {
    try {
      final String? location = await storageChannel.invokeMethod<String>(
        'saveToDownloads',
        {
          'sourcePath': sourcePath,
          'name': sanitizeFileName(fileName),
          'mimeType': mimeType,
        },
      );
      if (location == null || location.isEmpty) {
        throw const FileTransferException(
          'Could not save the file to Downloads.',
        );
      }
      return location;
    } on MissingPluginException {
      throw const FileTransferException(
        'Saving to Android Downloads is not available in this build.',
      );
    } on PlatformException catch (error) {
      throw FileTransferException(
        'Could not save the file to Downloads: ${error.message}',
      );
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Leftover temp file; harmless and ignored by the UI.
    }
  }
}
