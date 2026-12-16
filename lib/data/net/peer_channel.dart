import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

/// A newline-delimited connection to one peer.
///
/// During the handshake the lines are plain JSON frames signed with Ed25519.
/// After the key exchange the mesh wraps every line with the session cipher
/// before it reaches this channel, so nothing private travels in clear text.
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

  final StreamController<String> _lines = StreamController<String>();
  late final StreamSubscription<String> _subscription;
  bool _closed = false;

  Stream<String> get lines => _lines.stream;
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
    if (line.isEmpty || _closed) return;
    if (line.length > Wire.maxFrameBytes) {
      close();
      return;
    }
    _lines.add(line);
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
    await _lines.close();
  }
}
