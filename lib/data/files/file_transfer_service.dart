import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:path_provider/path_provider.dart';

import '../models/file_attachment.dart';
import '../net/protocol.dart';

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
  });

  final String ecosystemId;
  final String fileId;
  final int expectedSize;
  final String expectedSha256;
  final File partFile;
  int written;

  RandomAccessFile? _handle;
  bool get isClosed => _handle == null;
}

/// Local storage and byte-level helpers for ecosystem file sharing.
///
/// Layout under the application-support root:
///
/// - `shared/<ecosystemId>/<fileId>`: complete shared files, served to members.
/// - `transfers/<ecosystemId>__<fileId>.part`: incomplete incoming data.
/// - `downloads/<ecosystemId>/<original name>`: verified copies saved for the
///   user after a download. Names are made collision-safe.
///
/// Shared files are always addressed by their random file ID, never by a
/// user-supplied path, so filenames cannot escape these folders.
class FileTransferService {
  FileTransferService(this.root)
    : sharedRoot = Directory('${root.path}${Platform.pathSeparator}shared'),
      transferRoot = Directory(
        '${root.path}${Platform.pathSeparator}transfers',
      ),
      downloadRoot = Directory(
        '${root.path}${Platform.pathSeparator}downloads',
      );

  /// Opens the service in the same application-support root as the database.
  static Future<FileTransferService> open({Directory? storageDirectory}) async {
    final Directory root;
    if (storageDirectory != null) {
      root = storageDirectory;
    } else {
      final Directory base = await getApplicationSupportDirectory();
      root = Directory('${base.path}${Platform.pathSeparator}amethystecos');
    }
    await root.create(recursive: true);
    return FileTransferService(root);
  }

  final Directory root;
  final Directory sharedRoot;
  final Directory transferRoot;
  final Directory downloadRoot;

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
  Future<String> sha256File(File file) async {
    final DartSha256 algorithm = const DartSha256();
    final sink = algorithm.newHashSink();
    await for (final List<int> chunk in file.openRead()) {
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
    final DartSha256 algorithm = const DartSha256();
    final sink = algorithm.newHashSink();
    final IOSink out = part.openWrite();
    int copied = 0;
    try {
      await for (final List<int> chunk in source.openRead()) {
        sink.add(chunk);
        out.add(chunk);
        copied += chunk.length;
        onProgress?.call(copied);
      }
      await out.flush();
      await out.close();
      sink.close();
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
    final hash = await sink.hash();
    final String sha256 = _hex(hash.bytes);
    final Directory dir = _ecosystemDir(sharedRoot, ecosystemId);
    await dir.create(recursive: true);
    final File destination = sharedFile(ecosystemId, fileId);
    if (await destination.exists()) await destination.delete();
    await part.rename(destination.path);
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
    final String actualHash = await sha256File(part);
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

  /// Saves a verified file into the application's downloads folder.
  ///
  /// Existing user files are never overwritten: a numeric suffix is added.
  Future<File> exportDownload({
    required String ecosystemId,
    required String fileName,
    required File source,
  }) async {
    final Directory dir = _ecosystemDir(downloadRoot, ecosystemId);
    await dir.create(recursive: true);
    final String safeName = sanitizeFileName(fileName);
    final int dot = safeName.lastIndexOf('.');
    final String base = dot > 0 ? safeName.substring(0, dot) : safeName;
    final String extension = dot > 0 ? safeName.substring(dot) : '';
    File destination = File('${dir.path}${Platform.pathSeparator}$safeName');
    int counter = 1;
    while (await destination.exists()) {
      destination = File(
        '${dir.path}${Platform.pathSeparator}$base ($counter)$extension',
      );
      counter++;
    }
    final IOSink out = destination.openWrite();
    try {
      await out.addStream(source.openRead());
      await out.flush();
      await out.close();
    } on Object {
      try {
        await out.close();
      } on Object {
        // Already closed.
      }
      await _deleteQuietly(destination);
      rethrow;
    }
    return destination;
  }

  /// Removes all shared files, partial transfers and saved copies of one
  /// ecosystem. Never touches another ecosystem's folder.
  Future<void> deleteEcosystemData(String ecosystemId) async {
    if (!FileLimits.isEcosystemId(ecosystemId)) return;
    for (final Directory base in [sharedRoot, downloadRoot]) {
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
