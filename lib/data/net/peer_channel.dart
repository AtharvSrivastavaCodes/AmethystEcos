import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

/// A newline-delimited JSON connection to one peer.
///
/// Frames are not trusted here; the mesh verifies every signed frame against
/// the public key the peer proved during the handshake.
class PeerChannel {
  PeerChannel(this.socket, {required this.inbound}) {
    _subscription = socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onError: (Object _) => close(), onDone: close);
  }

  final Socket socket;
  final bool inbound;

  final StreamController<Map<String, Object?>> _frames =
      StreamController<Map<String, Object?>>();
  late final StreamSubscription<String> _subscription;
  bool _closed = false;

  Stream<Map<String, Object?>> get frames => _frames.stream;
  bool get isClosed => _closed;

  String get remoteAddress => socket.remoteAddress.address;

  bool sendRaw(String payload) {
    if (_closed) return false;
    try {
      socket.add(utf8.encode('$payload\n'));
      return true;
    } on Object {
      close();
      return false;
    }
  }

  void _onLine(String line) {
    if (line.isEmpty) return;
    if (line.length > Wire.maxFrameBytes) {
      close();
      return;
    }
    try {
      final Object? decoded = jsonDecode(line);
      if (decoded is! Map) return;
      _frames.add(Map<String, Object?>.from(decoded));
    } on Object {
      // A malformed line is ignored; the signature check is the real gate.
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    try {
      await socket.close();
    } on Object {
      // Already gone.
    }
    socket.destroy();
    await _frames.close();
  }
}
