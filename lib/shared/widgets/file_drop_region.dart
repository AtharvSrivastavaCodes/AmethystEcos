import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Receives file drag events from the Windows and Linux native runners.
///
/// The native side registers an OS drop target (OLE on Windows, GTK drag-dest
/// on Linux) and calls this channel with `dragEnter`, `dragLeave` and `drop`
/// (a list of absolute paths). On Android and in tests no native handler is
/// installed, so the channel stays silent and the widget behaves like a normal
/// container.
class FileDropRegion extends StatefulWidget {
  const FileDropRegion({
    super.key,
    required this.child,
    required this.onDragEnter,
    required this.onDragLeave,
    required this.onFilesDropped,
  });

  final Widget child;
  final VoidCallback onDragEnter;
  final VoidCallback onDragLeave;
  final Future<void> Function(List<String> paths) onFilesDropped;

  @override
  State<FileDropRegion> createState() => _FileDropRegionState();
}

class _FileDropRegionState extends State<FileDropRegion> {
  static const MethodChannel _channel = MethodChannel(
    'io.amethystecos/file_drop',
  );

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onCall);
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'dragEnter':
        widget.onDragEnter();
      case 'dragLeave':
        widget.onDragLeave();
      case 'drop':
        final Object? raw = call.arguments;
        final List<String> paths = [];
        if (raw is List) {
          for (final Object? item in raw) {
            if (item is String && item.isNotEmpty) paths.add(item);
          }
        }
        if (paths.isNotEmpty) {
          unawaited(widget.onFilesDropped(paths));
        }
      default:
        return null;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
