import 'package:flutter/foundation.dart';

/// Limits and wire constants for ecosystem file sharing.
abstract final class FileLimits {
  /// Raw chunk size. 192 KiB becomes ~256 KiB after base64, and ~342 KiB
  /// after the encrypted envelope's base64, still inside the 512 KiB signed
  /// frame limit with room for JSON fields and the signature.
  static const int chunkBytes = 192 * 1024;

  /// Bounded pipeline window: this many chunks may be sent before waiting
  /// for one cumulative acknowledgement.
  static const int windowChunks = 4;

  /// The receiver sends one cumulative acknowledgement per this many chunks.
  static const int ackEvery = 4;

  /// Files larger than this are refused before any transfer starts.
  static const int maxFileBytes = 1024 * 1024 * 1024; // 1 GiB
  static const int maxNameLength = 180;

  /// Shared file IDs are random, filesystem-safe tokens.
  static final RegExp fileIdPattern = RegExp(r'^file_[A-Za-z0-9_-]{6,72}$');

  /// Ecosystem IDs are random, filesystem-safe tokens.
  static final RegExp ecosystemIdPattern = RegExp(r'^eco_[A-Za-z0-9_-]{4,80}$');

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  static bool isFileId(String value) => fileIdPattern.hasMatch(value);

  static bool isEcosystemId(String value) => ecosystemIdPattern.hasMatch(value);

  static bool isSha256(String value) => _sha256Pattern.hasMatch(value);
}

/// Broad file categories used only to pick an icon and label in the chat.
enum FileCategory { document, image, video, audio, archive, code, other }

/// Makes a local filename safe for display and for download folders.
///
/// Storage itself never uses user-supplied names as paths: shared files are
/// stored by their random file ID, so a crafted name cannot traverse paths.
String sanitizeFileName(String raw, {String fallback = 'shared-file'}) {
  String name = raw.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '');
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  name = name.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (name.isEmpty || name == '.' || name == '..') return fallback;
  if (name.length > FileLimits.maxNameLength) {
    final int dot = name.lastIndexOf('.');
    final String extension = dot > 0 && name.length - dot <= 12
        ? name.substring(dot)
        : '';
    final int keep = FileLimits.maxNameLength - extension.length;
    name = '${name.substring(0, keep)}$extension';
  }
  return name;
}

bool _isSafeDisplayName(String name) {
  if (name.isEmpty || name.length > FileLimits.maxNameLength) return false;
  if (name.trim() != name) return false;
  if (name.contains('/') || name.contains('\\')) return false;
  if (name.contains('..')) return false;
  return !RegExp(r'[\x00-\x1f\x7f]').hasMatch(name);
}

/// Metadata for one file shared inside one ecosystem.
///
/// The bytes themselves never travel in this object. The sender stores them
/// locally and members exchange them over authenticated, encrypted connections
/// in chunks. The SHA-256 digest is checked before a received file is kept.
@immutable
class FileAttachment {
  const FileAttachment({
    required this.fileId,
    required this.name,
    required this.size,
    required this.sha256,
    this.mimeType,
    this.ownerDeviceId = '',
  });

  final String fileId;
  final String name;
  final int size;
  final String sha256;
  final String? mimeType;

  /// Device that originally shared the file.
  final String ownerDeviceId;

  String get extension {
    final int dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  FileCategory get category => fileCategoryFor(extension, mimeType);

  bool get isValid =>
      FileLimits.isFileId(fileId) &&
      _isSafeDisplayName(name) &&
      size >= 0 &&
      size <= FileLimits.maxFileBytes &&
      FileLimits.isSha256(sha256) &&
      (mimeType == null ||
          (mimeType!.length <= 120 && !mimeType!.contains('\n'))) &&
      (ownerDeviceId.isEmpty || ownerDeviceId.length <= 200);

  FileAttachment copyWith({String? ownerDeviceId}) {
    return FileAttachment(
      fileId: fileId,
      name: name,
      size: size,
      sha256: sha256,
      mimeType: mimeType,
      ownerDeviceId: ownerDeviceId ?? this.ownerDeviceId,
    );
  }

  Map<String, Object?> toJson() => {
    'fileId': fileId,
    'name': name,
    'size': size,
    'sha256': sha256,
    'mimeType': mimeType,
    'ownerDeviceId': ownerDeviceId,
  };

  /// Parses and validates metadata that came from disk or from a peer.
  static FileAttachment? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final Object? fileId = raw['fileId'];
    final Object? name = raw['name'];
    final Object? size = raw['size'];
    final Object? sha256 = raw['sha256'];
    final Object? mimeType = raw['mimeType'];
    final Object? owner = raw['ownerDeviceId'];
    if (fileId is! String || name is! String || sha256 is! String) {
      return null;
    }
    final int? bytes = switch (size) {
      final int value => value,
      final num value => value.toInt(),
      _ => null,
    };
    if (bytes == null) return null;
    final FileAttachment attachment = FileAttachment(
      fileId: fileId,
      name: name,
      size: bytes,
      sha256: sha256,
      mimeType: mimeType is String ? mimeType : null,
      ownerDeviceId: owner is String ? owner : '',
    );
    return attachment.isValid ? attachment : null;
  }
}

const Map<String, FileCategory> _categoryExtensions = {
  'doc': FileCategory.document,
  'docx': FileCategory.document,
  'odt': FileCategory.document,
  'rtf': FileCategory.document,
  'txt': FileCategory.document,
  'md': FileCategory.document,
  'pdf': FileCategory.document,
  'xls': FileCategory.document,
  'xlsx': FileCategory.document,
  'ppt': FileCategory.document,
  'pptx': FileCategory.document,
  'csv': FileCategory.document,
  'png': FileCategory.image,
  'jpg': FileCategory.image,
  'jpeg': FileCategory.image,
  'gif': FileCategory.image,
  'webp': FileCategory.image,
  'bmp': FileCategory.image,
  'svg': FileCategory.image,
  'heic': FileCategory.image,
  'mp4': FileCategory.video,
  'mkv': FileCategory.video,
  'mov': FileCategory.video,
  'webm': FileCategory.video,
  'avi': FileCategory.video,
  'mp3': FileCategory.audio,
  'wav': FileCategory.audio,
  'flac': FileCategory.audio,
  'ogg': FileCategory.audio,
  'm4a': FileCategory.audio,
  'aac': FileCategory.audio,
  'zip': FileCategory.archive,
  'rar': FileCategory.archive,
  '7z': FileCategory.archive,
  'tar': FileCategory.archive,
  'gz': FileCategory.archive,
  'bz2': FileCategory.archive,
  'xz': FileCategory.archive,
  'dart': FileCategory.code,
  'kt': FileCategory.code,
  'java': FileCategory.code,
  'py': FileCategory.code,
  'js': FileCategory.code,
  'ts': FileCategory.code,
  'c': FileCategory.code,
  'h': FileCategory.code,
  'cpp': FileCategory.code,
  'hpp': FileCategory.code,
  'cs': FileCategory.code,
  'go': FileCategory.code,
  'rs': FileCategory.code,
  'rb': FileCategory.code,
  'php': FileCategory.code,
  'swift': FileCategory.code,
  'json': FileCategory.code,
  'yaml': FileCategory.code,
  'yml': FileCategory.code,
  'xml': FileCategory.code,
  'html': FileCategory.code,
  'css': FileCategory.code,
  'sh': FileCategory.code,
  'sql': FileCategory.code,
};

FileCategory fileCategoryFor(String extension, String? mimeType) {
  final FileCategory? byExtension = _categoryExtensions[extension];
  if (byExtension != null) return byExtension;
  final String mime = (mimeType ?? '').toLowerCase();
  if (mime.startsWith('image/')) return FileCategory.image;
  if (mime.startsWith('video/')) return FileCategory.video;
  if (mime.startsWith('audio/')) return FileCategory.audio;
  if (mime.startsWith('text/')) return FileCategory.document;
  return FileCategory.other;
}

/// Simple MIME hint for files dropped or shared locally on desktop.
String? guessMimeType(String fileName) {
  final String extension = fileName.contains('.')
      ? fileName.split('.').last.toLowerCase()
      : '';
  return switch (fileCategoryFor(extension, null)) {
    FileCategory.image => 'image/$extension',
    FileCategory.video => 'video/$extension',
    FileCategory.audio => 'audio/$extension',
    FileCategory.document =>
      extension == 'pdf'
          ? 'application/pdf'
          : extension == 'txt' || extension == 'md'
          ? 'text/plain'
          : null,
    FileCategory.archive => 'application/zip',
    FileCategory.code => 'text/plain',
    FileCategory.other => null,
  };
}
