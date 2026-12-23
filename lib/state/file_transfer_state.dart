import 'package:flutter/foundation.dart';

/// State of a file download shown on one attachment card.
enum DownloadPhase { idle, downloading, completed, failed }

@immutable
class DownloadState {
  const DownloadState({
    required this.ecosystemId,
    required this.fileId,
    required this.phase,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.error,
    this.savedPath,
  });

  final String ecosystemId;
  final String fileId;
  final DownloadPhase phase;
  final int receivedBytes;
  final int totalBytes;
  final String? error;
  final String? savedPath;

  double get progress {
    if (totalBytes <= 0) return 0;
    final double value = receivedBytes / totalBytes;
    return value.clamp(0, 1).toDouble();
  }

  DownloadState copyWith({
    DownloadPhase? phase,
    int? receivedBytes,
    int? totalBytes,
    String? error,
    String? savedPath,
  }) {
    return DownloadState(
      ecosystemId: ecosystemId,
      fileId: fileId,
      phase: phase ?? this.phase,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      error: error ?? this.error,
      savedPath: savedPath ?? this.savedPath,
    );
  }
}

/// One local file being copied into ecosystem storage or waiting to finish.
@immutable
class FileUploadState {
  const FileUploadState({
    required this.id,
    required this.name,
    required this.totalBytes,
    required this.copiedBytes,
    this.done = false,
    this.error,
  });

  final String id;
  final String name;
  final int totalBytes;
  final int copiedBytes;
  final bool done;
  final String? error;

  double get progress {
    if (totalBytes <= 0) return 0;
    final double value = copiedBytes / totalBytes;
    return value.clamp(0, 1).toDouble();
  }

  FileUploadState copyWith({int? copiedBytes, bool? done, String? error}) {
    return FileUploadState(
      id: id,
      name: name,
      totalBytes: totalBytes,
      copiedBytes: copiedBytes ?? this.copiedBytes,
      done: done ?? this.done,
      error: error ?? this.error,
    );
  }
}
