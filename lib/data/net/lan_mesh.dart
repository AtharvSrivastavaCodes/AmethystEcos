import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/platform/app_platform.dart';
import '../identity/local_identity.dart';
import '../models/ecosystem_device.dart';
import 'lan_discovery.dart';
import 'peer_channel.dart';
import 'protocol.dart';
import 'secure_channel.dart';

/// Events produced by the local mesh, independent of Flutter widgets.
sealed class MeshEvent {
  const MeshEvent();
}

final class MeshPeerSeen extends MeshEvent {
  const MeshPeerSeen(this.peer);
  final DiscoveredPeer peer;
}

final class MeshPeerLost extends MeshEvent {
  const MeshPeerLost(this.deviceId);
  final String deviceId;
}

final class MeshPeerConnected extends MeshEvent {
  const MeshPeerConnected(this.device);
  final EcosystemDevice device;
}

final class MeshPeerDisconnected extends MeshEvent {
  const MeshPeerDisconnected(this.deviceId);
  final String deviceId;
}

final class MeshFrame extends MeshEvent {
  const MeshFrame(this.deviceId, this.frame);
  final String deviceId;
  final IncomingFrame frame;
}

final class MeshScanChanged extends MeshEvent {
  const MeshScanChanged(this.scanning);
  final bool scanning;
}

final class MeshNotice extends MeshEvent {
  const MeshNotice(this.message);
  final String message;
}

class _PeerSession {
  _PeerSession({
    required this.channel,
    required this.device,
    required this.cipher,
  });

  final PeerChannel channel;
  final EcosystemDevice device;
  final SessionCipher cipher;
}

/// UDP discovery plus authenticated TCP connections to the devices on the
/// same network.
///
/// The device with the lexicographically smaller ID dials first. If that
/// connection cannot be made (for example, a firewall blocks inbound TCP on
/// one device), the other device dials after a short delay. When both
/// directions succeed, the connection opened by the smaller ID wins. Every
/// frame after the handshake is signed and replayed frames are rejected.
class LanMesh {
  LanMesh({
    required this.identity,
    this.discoveryPort = Wire.discoveryPort,
    this.extraDiscoveryPorts = const [],
    this.bindAddress,
    this.discoveryEnabled = true,
    this.discoveryInterval = const Duration(
      seconds: Wire.discoveryIntervalSeconds,
    ),
  });

  LocalIdentity identity;
  final int discoveryPort;
  final List<int> extraDiscoveryPorts;
  final InternetAddress? bindAddress;
  final bool discoveryEnabled;
  final Duration discoveryInterval;

  final StreamController<MeshEvent> _events =
      StreamController<MeshEvent>.broadcast();
  final Map<String, DiscoveredPeer> _peers = {};
  final Map<String, _PeerSession> _sessions = {};
  final Map<String, DateTime> _dialAttempts = {};
  final FrameReplayGuard _guard = FrameReplayGuard();

  ServerSocket? _server;
  LanDiscovery? _discovery;
  Timer? _presenceTimer;
  Timer? _scanTimer;
  bool _running = false;
  bool _scanning = false;

  Stream<MeshEvent> get events => _events.stream;
  int? get port => _server?.port;
  bool get isRunning => _running;
  bool isConnected(String deviceId) => _sessions.containsKey(deviceId);

  /// Uses [value] for later beacons and handshakes. The device ID stays the
  /// same; this only refreshes the display name and metadata.
  void updateIdentity(LocalIdentity value) {
    identity = value;
    _discovery?.updateIdentity(value);
    _discovery?.announceNow();
  }

  List<EcosystemDevice> get discoveredDevices {
    final List<EcosystemDevice> devices = [
      for (final DiscoveredPeer peer in _peers.values) peer.toDevice(),
    ]..sort((EcosystemDevice a, EcosystemDevice b) => a.name.compareTo(b.name));
    return devices;
  }

  Future<void> start() async {
    if (_running) return;
    _server = await ServerSocket.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
      shared: false,
    );
    _server!.listen(
      _accept,
      onError: (Object error) {
        _events.add(MeshNotice('Connection listener error: $error'));
      },
    );
    _running = true;

    if (discoveryEnabled) {
      await _startDiscovery();
    }

    _presenceTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _expirePeers(),
    );
    scan();
  }

  Future<void> _startDiscovery() async {
    final int? tcpPort = _server?.port;
    if (tcpPort == null) return;
    final LanDiscovery discovery = LanDiscovery(
      identity: identity,
      tcpPort: tcpPort,
      port: discoveryPort,
      bindAddress: bindAddress,
      extraTargets: extraDiscoveryPorts,
      interval: discoveryInterval,
    );
    _discovery = discovery;
    discovery.beacons.listen(_onBeacon);
    discovery.errors.listen((String message) {
      _events.add(MeshNotice(message));
    });
    await discovery.start();
  }

  /// Stops discovery while the app is in the background; open connections and
  /// the listener stay alive so a visible conversation keeps working.
  Future<void> setActive(bool active) async {
    if (!_running) return;
    if (active) {
      if (discoveryEnabled && (_discovery == null || !_discovery!.isRunning)) {
        if (_discovery == null) {
          await _startDiscovery();
        } else {
          await _discovery!.start();
          scan();
        }
      }
    } else {
      await _discovery?.stop();
      if (_scanning) {
        _scanning = false;
        _events.add(const MeshScanChanged(false));
      }
    }
  }

  /// Refreshes presence and shows the scanning state for a short moment.
  void scan() {
    _discovery?.announceNow();
    _scanning = true;
    _events.add(const MeshScanChanged(true));
    _scanTimer?.cancel();
    _scanTimer = Timer(const Duration(seconds: 3), () {
      _scanning = false;
      if (!_events.isClosed) _events.add(const MeshScanChanged(false));
    });
  }

  void stopScan() {
    _scanTimer?.cancel();
    if (!_scanning) return;
    _scanning = false;
    if (!_events.isClosed) _events.add(const MeshScanChanged(false));
  }

  /// Opens a direct connection without waiting for a beacon. Used by tests and
  /// by a manual "connect by address" flow; the handshake is identical.
  Future<void> connectToEndpoint(String address, int port) async {
    final Socket socket = await Socket.connect(
      address,
      port,
      timeout: const Duration(seconds: 4),
    );
    socket.setOption(SocketOption.tcpNoDelay, true);
    unawaited(_handshake(PeerChannel(socket, inbound: false), manual: true));
  }

  void _onBeacon(DiscoveredPeer peer) {
    _peers[peer.id] = peer;
    _events.add(MeshPeerSeen(peer));

    // A device with several interfaces (or a loopback test) can send beacons
    // from different source addresses. Do not tear down a live authenticated
    // session for that: the address is only a hint for the next dial. If the
    // peer really restarted or changed networks, its socket closes and the
    // next beacon dials the new address.
    unawaited(_dial(peer));
  }

  Future<void> _dial(DiscoveredPeer peer) async {
    if (!_running || _sessions.containsKey(peer.id)) return;

    final DateTime now = DateTime.now();
    final DateTime? last = _dialAttempts[peer.id];
    if (last != null && now.difference(last) < const Duration(seconds: 3)) {
      return;
    }
    _dialAttempts[peer.id] = now;

    // The smaller ID dials at once. The larger ID only dials when the first
    // direction did not connect, so a device behind an inbound firewall can
    // still reach the other device with an outgoing connection.
    if (identity.deviceId.compareTo(peer.id) > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (!_running || _sessions.containsKey(peer.id)) return;
    }

    try {
      final Socket socket = await Socket.connect(
        peer.address,
        peer.port,
        timeout: const Duration(seconds: 4),
      );
      socket.setOption(SocketOption.tcpNoDelay, true);
      unawaited(
        _handshake(PeerChannel(socket, inbound: false), expected: peer),
      );
    } on Object {
      // The peer may have stopped or changed address; the next beacon retries.
    }
  }

  void _accept(Socket socket) {
    if (!_running) {
      socket.destroy();
      return;
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    unawaited(_handshake(PeerChannel(socket, inbound: true)));
  }

  Future<void> _handshake(
    PeerChannel channel, {
    DiscoveredPeer? expected,
    bool manual = false,
  }) async {
    final EphemeralKey ephemeral = await EphemeralKey.generate();
    bool helloVerified = false;
    SessionCipher? cipher;
    String? peerId;
    List<int>? peerKey;
    String peerName = 'Amethyst device';
    AppPlatform peerPlatform = AppPlatform.unknown;
    String peerOs = '';
    String? peerKeyBase64;
    // A stalled handshake must not keep a socket open forever.
    final Timer handshakeTimer = Timer(const Duration(seconds: 10), () {
      if (cipher == null) unawaited(channel.close());
    });

    Future<void> reject() async {
      handshakeTimer.cancel();
      await channel.close();
    }

    void sendHello() {
      channel.sendRaw(
        jsonEncode({
          't': 'hello',
          'v': Wire.version,
          'id': identity.deviceId,
          'k': identity.publicKeyBase64,
          'n': identity.name,
          'p': identity.platform.storageKey,
          'o': identity.osVersion,
          'manual': manual,
        }),
      );
    }

    sendHello();

    Future<void> onLine(String line) async {
      if (channel.isClosed) return;
      Map<String, Object?>? frame;
      try {
        final Object? decoded = jsonDecode(line);
        if (decoded is Map) frame = Map<String, Object?>.from(decoded);
      } on Object {
        frame = null;
      }
      if (frame == null) {
        await reject();
        return;
      }

      if (!helloVerified) {
        // The first line must be the peer's hello and must match the key
        // fingerprint that forms its device ID.
        final List<int>? key = await _readHello(frame, channel, expected);
        if (key == null) {
          await reject();
          return;
        }
        peerId = frame['id']! as String;
        peerKey = key;
        peerKeyBase64 = frame['k']! as String;
        peerName = (frame['n'] as String?)?.trim().isNotEmpty == true
            ? (frame['n']! as String)
            : 'Amethyst device';
        peerPlatform = AppPlatformInfo.fromStorageKey(frame['p'] as String?);
        peerOs = (frame['o'] as String?) ?? '';
        helloVerified = true;

        // The signed auth frame proves possession of the identity key and
        // carries the ephemeral X25519 key used for the encrypted session.
        channel.sendRaw(
          await identity.crypto.signFrame(
            type: 'auth',
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            nonce: Wire.randomNonce(),
            body: <String, Object?>{
              'epk': ephemeral.publicKeyBase64,
              'v': Wire.version,
            },
          ),
        );
        return;
      }

      final IncomingFrame? verified;
      if (cipher == null) {
        // Plain-text auth frame: verify signature, nonce and freshness.
        verified = await verifyIncomingFrame(
          raw: frame,
          senderPublicKey: peerKey!,
          guard: _guard,
        );
      } else {
        final SessionCipher active = cipher!;
        final Map<String, Object?>? clear = await active.decrypt(line);
        if (clear == null) {
          await reject();
          return;
        }
        verified = await verifyIncomingFrame(
          raw: clear,
          senderPublicKey: peerKey!,
          guard: _guard,
        );
      }
      if (verified == null || verified.from != peerId) {
        await reject();
        return;
      }

      if (cipher == null) {
        if (verified.type != 'auth' ||
            (verified.integer('v') ?? 0) != Wire.version) {
          await reject();
          return;
        }
        final String? epkText = verified.string('epk');
        if (epkText == null) {
          await reject();
          return;
        }
        List<int> peerEphemeral;
        try {
          peerEphemeral = base64Decode(epkText);
        } on Object {
          await reject();
          return;
        }
        if (peerEphemeral.length != 32) {
          await reject();
          return;
        }
        final SessionCipher derived = await SessionCipher.derive(
          own: ephemeral,
          peerPublicKey: peerEphemeral,
          ownDeviceId: identity.deviceId,
          peerDeviceId: peerId!,
          initiator: !channel.inbound,
        );
        cipher = derived;
        handshakeTimer.cancel();

        final String id = peerId!;
        // Two devices can dial each other at the same time. The connection
        // opened by the smaller device ID is preferred; if only the reverse
        // direction works, it is accepted as the fallback.
        final String dialerId = channel.inbound ? id : identity.deviceId;
        final String listenerId = channel.inbound ? identity.deviceId : id;
        final bool newIsCanonical = dialerId.compareTo(listenerId) < 0;
        final _PeerSession? existing = _sessions[id];
        if (existing != null) {
          final String existingDialer = existing.channel.inbound
              ? id
              : identity.deviceId;
          final String existingListener = existing.channel.inbound
              ? identity.deviceId
              : id;
          final bool existingIsCanonical =
              existingDialer.compareTo(existingListener) < 0;
          if (existingIsCanonical || !newIsCanonical) {
            await reject();
            return;
          }
        }
        final EcosystemDevice device = EcosystemDevice(
          id: id,
          name: peerName,
          platform: peerPlatform,
          osVersion: peerOs,
          lastSeen: DateTime.now(),
          ipAddress: channel.remoteAddress,
          publicKeyBase64: peerKeyBase64,
        );
        _sessions[id] = _PeerSession(
          channel: channel,
          device: device,
          cipher: derived,
        );
        if (existing != null) unawaited(existing.channel.close());
        _events.add(MeshPeerConnected(device));
        return;
      }

      _events.add(MeshFrame(peerId!, verified));
    }

    // Lines are handled in order; signature and decryption steps are
    // asynchronous and must not let a later frame overtake an earlier one.
    Future<void> chain = Future<void>.value();
    channel.lines.listen(
      (String line) {
        chain = chain
            .then((_) async {
              if (channel.isClosed) return;
              await onLine(line);
            })
            .catchError((Object _) async {
              handshakeTimer.cancel();
              await channel.close();
            });
      },
      onError: (Object _) {
        handshakeTimer.cancel();
        channel.close();
      },
      onDone: () {
        handshakeTimer.cancel();
        final String? id = peerId;
        channel.close();
        if (id != null) _removeSession(id, channel);
      },
    );
  }

  Future<List<int>?> _readHello(
    Map<String, Object?> frame,
    PeerChannel channel,
    DiscoveredPeer? expected,
  ) async {
    if (frame['t'] != 'hello' || frame['v'] != Wire.version) return null;
    final Object? idValue = frame['id'];
    final Object? keyValue = frame['k'];
    if (idValue is! String || keyValue is! String) return null;

    Uint8List key;
    try {
      key = base64Decode(keyValue);
    } on Object {
      return null;
    }
    if (key.length != 32) return null;
    if (await DeviceCrypto.fingerprint(key) != idValue) return null;
    if (idValue == identity.deviceId) return null;

    // Either side may dial: the canonical connection is chosen when the
    // session is stored, and a manual connect is always allowed.
    if (expected != null) {
      if (expected.id != idValue || expected.publicKeyBase64 != keyValue) {
        return null;
      }
    }
    return key;
  }

  void _removeSession(String deviceId, PeerChannel channel) {
    final _PeerSession? session = _sessions[deviceId];
    if (session == null || session.channel != channel) return;
    _sessions.remove(deviceId);
    _guard.forget(deviceId);
    _events.add(MeshPeerDisconnected(deviceId));
  }

  void _dropSession(String deviceId) {
    final _PeerSession? session = _sessions.remove(deviceId);
    if (session == null) return;
    session.channel.close();
    _guard.forget(deviceId);
    _events.add(MeshPeerDisconnected(deviceId));
  }

  void _expirePeers() {
    final DateTime now = DateTime.now();
    final List<String> lost = [];
    for (final MapEntry<String, DiscoveredPeer> entry in _peers.entries) {
      // A live connection proves the peer is still there even when discovery
      // is paused in the background and no beacons are arriving.
      if (_sessions.containsKey(entry.key)) continue;
      if (now.difference(entry.value.seenAt).inSeconds >
          Wire.peerTimeoutSeconds) {
        lost.add(entry.key);
      }
    }
    for (final String id in lost) {
      _peers.remove(id);
      _dialAttempts.remove(id);
      _events.add(MeshPeerLost(id));
      _dropSession(id);
    }
  }

  /// Sends one signed frame. Returns false when the peer is not connected.
  Future<bool> send(
    String deviceId,
    String type,
    Map<String, Object?> body,
  ) async {
    final _PeerSession? session = _sessions[deviceId];
    if (session == null || session.channel.isClosed) return false;
    final String signed = await identity.crypto.signFrame(
      type: type,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      nonce: Wire.randomNonce(),
      body: body,
    );
    final Map<String, Object?> frame = Map<String, Object?>.from(
      jsonDecode(signed) as Map,
    );
    final String sealed = await session.cipher.encrypt(frame);
    final bool sent = session.channel.sendRaw(sealed);
    if (!sent) _dropSession(deviceId);
    return sent;
  }

  /// Sends to every connected device in [deviceIds], returning those reached.
  Future<List<String>> broadcast(
    Iterable<String> deviceIds,
    String type,
    Map<String, Object?> body,
  ) async {
    final List<String> delivered = [];
    for (final String id in deviceIds.toSet()) {
      if (await send(id, type, body)) delivered.add(id);
    }
    return delivered;
  }

  Future<void> stop() async {
    _running = false;
    _presenceTimer?.cancel();
    _scanTimer?.cancel();
    // Copy first: closing a channel can make the peer's disconnect handler
    // remove its session from the map while this loop is running.
    final List<_PeerSession> sessions = List<_PeerSession>.of(_sessions.values);
    _sessions.clear();
    for (final _PeerSession session in sessions) {
      await session.channel.close();
    }
    await _discovery?.dispose();
    _discovery = null;
    await _server?.close();
    _server = null;
    _peers.clear();
    _dialAttempts.clear();
  }

  Future<void> dispose() async {
    await stop();
    await _events.close();
  }
}
