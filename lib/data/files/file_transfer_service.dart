import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' show DartHashSink, DartSha256;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

import '../models/file_attachment.dart';
import '../net/protocol.dart';
import 'download_location_service.dart';

/// A clear, user-visible file transfer failure.
class FileTransferException implements Exception {
  const FileTransferException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A file that was copied into application-managed shared storage.
class StoredFile {
  const StoredFile({
    required this.fileId,
    required this.name,
    required this.size,
    required this.sha256,
    required this.file,
    this.mimeType,
  });

  final String fileId;
  final String name;
  final int size;
  final String sha256;
  final File file;
  final String? mimeType;

  FileAttachment toAttachment(String ownerDeviceId) => FileAttachment(
    fileId: fileId,
    name: name,
    size: size,
    sha256: sha256,
    mimeType: mimeType,
    ownerDeviceId: ownerDeviceId,
  );
}

/// One in-progress incoming transfer. Partial bytes live only in the temporary
/// transfer folder and are moved into shared storage after verification.
class ReceiveSession {
  ReceiveSession._({
    required this.ecosystemId,
    required this.fileId,
    required this.expectedSize,
    required this.expectedSha256,
    required this.partFile,
    required this.written,
    required this.hashSink,
  });

  final String ecosystemId;
  final String fileId;
  final int expectedSize;
  final String expectedSha256;
  final File partFile;
  int written;

  RandomAccessFile? _handle;
  DartHashSink? hashSink;
  bool get isClosed => _handle == null;
}

/// Local storage and byte-level helpers for ecosystem file sharing.
///
/// Layout under the application-support root:
///
/// - `shared/<ecosystemId>/<fileId>`: complete shared files, served to members.
/// - `transfers/<ecosystemId>__<fileId>.part`: incomplete incoming data.
/// - `downloads/<ecosystemId>/<original name>` (legacy): copies saved by
///   older releases inside the app folder. Kept for migration and never
///   deleted automatically.
///
/// Verified downloads are saved in the operating system's standard Downloads
/// folder (see [DownloadLocationService]). Shared files are always addressed
/// by their random file ID, never by a user-supplied path, so filenames cannot
/// escape these folders.
class FileTransferService {
  FileTransferService(
    this.root, {
    Directory? downloadDirectory,
    this.useAndroidMediaStore = false,
  }) : sharedRoot = Directory('${root.path}${Platform.pathSeparator}shared'),
       transferRoot = Directory(
         '${root.path}${Platform.pathSeparator}transfers',
       ),
       legacyDownloadRoot = Directory(
         '${root.path}${Platform.pathSeparator}downloads',
       ),
       downloadRoot =
           downloadDirectory ??
           Directory('${root.path}${Platform.pathSeparator}downloads');

  /// Opens the service in the same application-support root as the database.
  ///
  /// In production, downloads go to the system Downloads directory. When a
  /// custom [storageDirectory] is given (tests), downloads stay inside it
  /// unless [downloadDirectory] is set explicitly.
  static Future<FileTransferService> open({
    Directory? storageDirectory,
    Directory? downloadDirectory,
  }) async {
    final Directory root;
    if (storageDirectory != null) {
      root = storageDirectory;
    } else {
      final Directory base = await getApplicationSupportDirectory();
      root = Directory('${base.path}${Platform.pathSeparator}amethystecos');
    }
    await root.create(recursive: true);
    if (downloadDirectory != null) {
      await downloadDirectory.create(recursive: true);
      return FileTransferService(root, downloadDirectory: downloadDirectory);
    }
    if (storageDirectory != null) {
      final Directory local = Directory(
        '${root.path}${Platform.pathSeparator}downloads',
      );
      await local.create(recursive: true);
      return FileTransferService(root, downloadDirectory: local);
    }
    final Directory systemDownloads = await DownloadLocationService.resolve();
    return FileTransferService(
      root,
      downloadDirectory: systemDownloads,
      useAndroidMediaStore: !kIsWeb && Platform.isAndroid,
    );
  }

  final Directory root;
  final Directory sharedRoot;
  final Directory transferRoot;
  final Directory legacyDownloadRoot;
  final Directory downloadRoot;

  /// True when verified downloads should be inserted through Android
  /// MediaStore instead of writing directly into [downloadRoot].
  final bool useAndroidMediaStore;

  void _checkIds(String ecosystemId, String fileId) {
    if (!FileLimits.isEcosystemId(ecosystemId)) {
      throw const FileTransferException('Invalid ecosystem reference.');
    }
    if (!FileLimits.isFileId(fileId)) {
      throw const FileTransferException('Invalid file reference.');
    }
  }

  Directory _ecosystemDir(Directory base, String ecosystemId) {
    if (!FileLimits.isEcosystemId(ecosystemId)) {
      throw const FileTransferException('Invalid ecosystem reference.');
    }
    return Directory('${base.path}${Platform.pathSeparator}$ecosystemId');
  }

  File sharedFile(String ecosystemId, String fileId) {
    _checkIds(ecosystemId, fileId);
    return File(
      '${_ecosystemDir(sharedRoot, ecosystemId).path}'
      '${Platform.pathSeparator}$fileId',
    );
  }

  /// Returns the local shared copy only when it really exists on disk.
  File? localSharedFile(String ecosystemId, String fileId) {
    if (!FileLimits.isEcosystemId(ecosystemId) ||
        !FileLimits.isFileId(fileId)) {
      return null;
    }
    final File file = sharedFile(ecosystemId, fileId);
    return file.existsSync() ? file : null;
  }

  bool hasSharedFile(String ecosystemId, String fileId) =>
      localSharedFile(ecosystemId, fileId) != null;

  /// Random file IDs that this device can serve for [ecosystemId].
  List<String> sharedFileIds(String ecosystemId) {
    if (!FileLimits.isEcosystemId(ecosystemId)) return const [];
    final Directory dir = _ecosystemDir(sharedRoot, ecosystemId);
    if (!dir.existsSync()) return const [];
    final List<String> ids = [];
    for (final FileSystemEntity entity in dir.listSync()) {
      if (entity is! File) continue;
      final String name = entity.uri.pathSegments.last;
      if (FileLimits.isFileId(name)) ids.add(name);
    }
    ids.sort();
    return ids;
  }

  File _metaFile(String ecosystemId, String fileId) {
    _checkIds(ecosystemId, fileId);
    return File(
      '${_ecosystemDir(sharedRoot, ecosystemId).path}'
      '${Platform.pathSeparator}$fileId.meta',
    );
  }

  /// Remembers a verified SHA-256 next to the shared file so serving or
  /// resuming the unchanged file does not hash it again (FILE-002).
  Future<void> rememberFileHash({
    required String ecosystemId,
    required String fileId,
    required int size,
    required String sha256,
    required int modifiedMs,
  }) async {
    try {
      await _ecosystemDir(sharedRoot, ecosystemId).create(recursive: true);
      await _metaFile(ecosystemId, fileId).writeAsString(
        jsonEncode({'size': size, 'sha256': sha256, 'mtime': modifiedMs}),
      );
    } on Object {
      // Metadata is a cache; a missing sidecar only costs a future rehash.
    }
  }

  /// Returns the cached hash only when the file size and modification time
  /// still match the values recorded after verification.
  Future<String?> cachedFileHash(String ecosystemId, String fileId) async {
    try {
      final File meta = _metaFile(ecosystemId, fileId);
      if (!await meta.exists()) return null;
      final Object? decoded = jsonDecode(await meta.readAsString());
      if (decoded is! Map) return null;
      final Object? size = decoded['size'];
      final Object? sha = decoded['sha256'];
      final Object? mtime = decoded['mtime'];
      if (size is! int || sha is! String || mtime is! int) return null;
      final File file = sharedFile(ecosystemId, fileId);
      final FileStat stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      if (stat.size != size) return null;
      if (stat.modified.millisecondsSinceEpoch != mtime) return null;
      return sha;
    } on Object {
      return null;
    }
  }

  /// Reuses trusted stored metadata when the file is unchanged, otherwise
  /// hashes it once and stores the result.
  Future<String> cachedOrComputeHash({
    required String ecosystemId,
    required String fileId,
    required File file,
  }) async {
    final String? cached = await cachedFileHash(ecosystemId, fileId);
    if (cached != null) return cached;
    final String sha = await sha256File(file);
    try {
      final FileStat stat = await file.stat();
      await rememberFileHash(
        ecosystemId: ecosystemId,
        fileId: fileId,
        size: stat.size,
        sha256: sha,
        modifiedMs: stat.modified.millisecondsSinceEpoch,
      );
    } on Object {
      // Hashing still succeeded; caching is optional.
    }
    return sha;
  }

  File _partFile(String ecosystemId, String fileId) {
    _checkIds(ecosystemId, fileId);
    return File(
      '${transferRoot.path}${Platform.pathSeparator}'
      '${ecosystemId}__$fileId.part',
    );
  }

  /// Bytes already received for a partial transfer, used for resume.
  int partialLength(String ecosystemId, String fileId) {
    final File part = _partFile(ecosystemId, fileId);
    if (!part.existsSync()) return 0;
    try {
      return part.lengthSync();
    } on FileSystemException {
      return 0;
    }
  }

  Future<void> discardPartial(String ecosystemId, String fileId) async {
    final File part = _partFile(ecosystemId, fileId);
    try {
      if (await part.exists()) await part.delete();
    } on FileSystemException {
      // A leftover temp file may still be locked; the next receive replaces it.
    }
  }

  static String _hex(List<int> bytes) {
    final StringBuffer buffer = StringBuffer();
    for (final int byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// Streams [file] through SHA-256 without loading it all into memory.
  ///
  /// Hashing runs in a short-lived isolate so a large transfer never blocks
  /// the Flutter UI isolate on Windows, Linux or Android.
  Future<String> sha256File(File file) async {
    final String path = file.path;
    try {
      return await Isolate.run(() => _hashFileInIsolate(path));
    } on Object {
      // Falling back in-process keeps hashing working in restricted hosts.
      return _hashFileInIsolate(path);
    }
  }

  static Future<String> _hashFileInIsolate(String path) async {
    final DartSha256 algorithm = const DartSha256();
    final sink = algorithm.newHashSink();
    await for (final List<int> chunk in File(path).openRead()) {
      sink.add(chunk);
    }
    sink.close();
    final hash = await sink.hash();
    return _hex(hash.bytes);
  }

  /// Copies a selected file into shared storage and returns its metadata.
  ///
  /// The transfer is streamed, hashed while copying, and only moved to its
  /// final name after the copy is complete.
  Future<StoredFile> importFile({
    required String ecosystemId,
    required File source,
    String? displayName,
    String? mimeType,
    void Function(int copiedBytes)? onProgress,
  }) async {
    if (!FileLimits.isEcosystemId(ecosystemId)) {
      throw const FileTransferException('Invalid ecosystem reference.');
    }
    if (!await source.exists()) {
      throw const FileTransferException('The selected file no longer exists.');
    }
    final int size = await source.length();
    if (size > FileLimits.maxFileBytes) {
      throw const FileTransferException(
        'This file is too large to share (limit 1 GiB).',
      );
    }
    final String name = sanitizeFileName(
      displayName ?? source.uri.pathSegments.last,
    );
    String fileId = 'file_${Wire.randomNonce(12)}';
    while (sharedFile(ecosystemId, fileId).existsSync()) {
      fileId = 'file_${Wire.randomNonce(12)}';
    }
    await transferRoot.create(recursive: true);
    final File part = _partFile(ecosystemId, fileId);
    final IOSink out = part.openWrite();
    final DartHashSink sink = const DartSha256().newHashSink();
    int copied = 0;
    try {
      await for (final List<int> chunk in source.openRead()) {
        out.add(chunk);
        sink.add(chunk);
        copied += chunk.length;
        onProgress?.call(copied);
      }
      await out.flush();
      await out.close();
    } on Object {
      try {
        await out.close();
      } on Object {
        // Already closed or broken.
      }
      await _deleteQuietly(part);
      rethrow;
    }
    if (copied != size) {
      await _deleteQuietly(part);
      throw const FileTransferException(
        'The file changed while it was being copied. Try again.',
      );
    }
    // SHA-256 was computed incrementally while copying; no second read pass.
    sink.close();
    final sha256 = _hex((await sink.hash()).bytes);
    final Directory dir = _ecosystemDir(sharedRoot, ecosystemId);
    await dir.create(recursive: true);
    final File destination = sharedFile(ecosystemId, fileId);
    if (await destination.exists()) await destination.delete();
    await part.rename(destination.path);
    try {
      final FileStat stat = await destination.stat();
      await rememberFileHash(
        ecosystemId: ecosystemId,
        fileId: fileId,
        size: stat.size,
        sha256: sha256,
        modifiedMs: stat.modified.millisecondsSinceEpoch,
      );
    } on Object {
      // Metadata is optional; the import result already has the hash.
    }
    return StoredFile(
      fileId: fileId,
      name: name,
      size: size,
      sha256: sha256,
      file: destination,
      mimeType: mimeType,
    );
  }

  /// Reads one bounded chunk for sending.
  Future<Uint8List> readChunk(File file, int offset, int length) async {
    final RandomAccessFile handle = await file.open(mode: FileMode.read);
    try {
      await handle.setPosition(offset);
      final Uint8List bytes = await handle.read(length);
      return bytes;
    } finally {
      await handle.close();
    }
  }

  /// Prepares a partial file for an incoming transfer.
  ///
  /// [offset] is the number of bytes already held. Zero restarts from the
  /// beginning; a matching offset resumes the existing partial file.
  Future<ReceiveSession> beginReceive({
    required String ecosystemId,
    required FileAttachment attachment,
    required int offset,
  }) async {
    _checkIds(ecosystemId, attachment.fileId);
    if (!attachment.isValid) {
      throw const FileTransferException('Invalid file metadata.');
    }
    if (offset < 0 || offset > attachment.size) {
      throw const FileTransferException('Invalid resume position.');
    }
    await transferRoot.create(recursive: true);
    final File part = _partFile(ecosystemId, attachment.fileId);
    final int existing = (await part.exists()) ? await part.length() : 0;
    if (offset == 0 && existing > 0) {
      await part.delete();
    } else if (existing != offset) {
      throw const FileTransferException(
        'The partial download does not match the resume position.',
      );
    }
    // Feed the incremental hash with any resumed bytes first, then with each
    // incoming chunk, so completion does not need a full extra read pass.
    final DartHashSink sink = const DartSha256().newHashSink();
    if (offset > 0) {
      await for (final List<int> chunk in part.openRead()) {
        sink.add(chunk);
      }
    }
    final RandomAccessFile handle = await part.open(
      mode: offset > 0 ? FileMode.append : FileMode.write,
    );
    final ReceiveSession session = ReceiveSession._(
      ecosystemId: ecosystemId,
      fileId: attachment.fileId,
      expectedSize: attachment.size,
      expectedSha256: attachment.sha256,
      partFile: part,
      written: offset,
      hashSink: sink,
    );
    session._handle = handle;
    return session;
  }

  Future<void> writeChunk(
    ReceiveSession session,
    int offset,
    Uint8List bytes,
  ) async {
    final RandomAccessFile? handle = session._handle;
    if (handle == null) {
      throw const FileTransferException('The transfer is no longer active.');
    }
    if (offset != session.written) {
      throw const FileTransferException('Out-of-order file data.');
    }
    if (session.written + bytes.length > session.expectedSize) {
      throw const FileTransferException(
        'The sender sent more data than expected.',
      );
    }
    await handle.writeFrom(bytes);
    session.hashSink?.add(bytes);
    session.written += bytes.length;
  }

  /// Verifies size and SHA-256, then moves the result into shared storage.
  Future<StoredFile> finishReceive(
    ReceiveSession session, {
    required String name,
    String? mimeType,
  }) async {
    final RandomAccessFile? handle = session._handle;
    session._handle = null;
    if (handle != null) {
      await handle.flush();
      await handle.close();
    }
    final File part = session.partFile;
    final int actualSize = (await part.exists()) ? await part.length() : 0;
    if (actualSize != session.expectedSize) {
      await _deleteQuietly(part);
      throw const FileTransferException(
        'The received file is incomplete or has the wrong size.',
      );
    }
    final DartHashSink? sink = session.hashSink;
    session.hashSink = null;
    String actualHash;
    if (sink != null) {
      sink.close();
      actualHash = _hex((await sink.hash()).bytes);
    } else {
      actualHash = await sha256File(part);
    }
    if (actualHash != session.expectedSha256) {
      await _deleteQuietly(part);
      throw const FileTransferException(
        'The received file failed its integrity check.',
      );
    }
    final Directory dir = _ecosystemDir(sharedRoot, session.ecosystemId);
    await dir.create(recursive: true);
    final File destination = sharedFile(session.ecosystemId, session.fileId);
    if (await destination.exists()) await destination.delete();
    final File stored = await part.rename(destination.path);
    try {
      final FileStat stat = await stored.stat();
      await rememberFileHash(
        ecosystemId: session.ecosystemId,
        fileId: session.fileId,
        size: stat.size,
        sha256: actualHash,
        modifiedMs: stat.modified.millisecondsSinceEpoch,
      );
    } on Object {
      // Metadata is optional; verification already succeeded.
    }
    return StoredFile(
      fileId: session.fileId,
      name: sanitizeFileName(name),
      size: actualSize,
      sha256: actualHash,
      file: stored,
      mimeType: mimeType,
    );
  }

  /// Stops a receive. Keeps partial bytes for resume unless [removePartial].
  Future<void> abortReceive(
    ReceiveSession session, {
    bool removePartial = false,
  }) async {
    final RandomAccessFile? handle = session._handle;
    session._handle = null;
    session.hashSink = null;
    if (handle != null) {
      try {
        await handle.close();
      } on FileSystemException {
        // Already closed.
      }
    }
    if (removePartial) await _deleteQuietly(session.partFile);
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Best effort on temp files; the next transfer overwrites the name.
    }
  }

  /// Saves a verified file into the system Downloads directory.
  ///
  /// Existing user files are never overwritten: a numeric suffix is added.
  /// On Android the file is inserted through MediaStore so it is visible in
  /// the system file manager. On desktop it is streamed into a temp file and
  /// renamed into place, so a partial copy never appears as a finished file.
  Future<File> exportDownload({
    required String ecosystemId,
    required String fileName,
    required File source,
    String? mimeType,
  }) async {
    final String safeName = sanitizeFileName(fileName);
    if (useAndroidMediaStore) {
      final String location =
          await DownloadLocationService.saveToAndroidDownloads(
            sourcePath: source.path,
            fileName: safeName,
            mimeType: mimeType,
          );
      return File(location);
    }
    return DownloadLocationService.writeUniqueFile(
      directory: downloadRoot,
      fileName: safeName,
      source: source.openRead(),
    );
  }

  /// Removes all shared files, partial transfers and legacy app copies of one
  /// ecosystem. User files in the system Downloads directory are never
  /// deleted.
  Future<void> deleteEcosystemData(String ecosystemId) async {
    if (!FileLimits.isEcosystemId(ecosystemId)) return;
    for (final Directory base in [sharedRoot, legacyDownloadRoot]) {
      final Directory dir = _ecosystemDir(base, ecosystemId);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    if (await transferRoot.exists()) {
      await for (final FileSystemEntity entity in transferRoot.list()) {
        final String name = entity.uri.pathSegments.last;
        if (name.startsWith('${ecosystemId}__') && entity is File) {
          await _deleteQuietly(entity);
        }
      }
    }
  }
}
