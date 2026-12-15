import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/platform/app_platform.dart';
import '../identity/local_identity.dart';
import '../models/ecosystem_device.dart';
import 'protocol.dart';

/// The UDP presence beacon of one device.
///
/// Beacon contents are hints only. Identity, message authenticity and
/// membership are proved later by signed TCP frames.
class LanDiscovery {
  LanDiscovery({
    required this.identity,
    required this.tcpPort,
    this.port = Wire.discoveryPort,
    this.bindAddress,
    this.extraTargets = const [],
    this.interval = const Duration(seconds: Wire.discoveryIntervalSeconds),
  });

  final LocalIdentity identity;
  final int tcpPort;
  final int port;
  final InternetAddress? bindAddress;

  /// Extra discovery ports used by tests and by two instances on one machine.
  final List<int> extraTargets;
  final Duration interval;

  final StreamController<DiscoveredPeer> _beacons =
      StreamController<DiscoveredPeer>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();

  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _running = false;
  int? _boundPort;

  Stream<DiscoveredPeer> get beacons => _beacons.stream;
  Stream<String> get errors => _errors.stream;
  bool get isRunning => _running;
  int? get boundPort => _boundPort;

  Future<void> start() async {
    if (_running) return;
    try {
      _socket = await RawDatagramSocket.bind(
        bindAddress ?? InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
      _socket!.broadcastEnabled = true;
      _boundPort = _socket!.port;
      _socket!.listen(_onSocketEvent);
      _running = true;
      _sendBeacon();
      _timer = Timer.periodic(interval, (_) => _sendBeacon());
    } on Object catch (error) {
      _errors.add('Discovery could not start: $error');
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
    _running = false;
  }

  /// Sends a beacon right away instead of waiting for the next interval.
  void announceNow() => _sendBeacon();

  Future<void> dispose() async {
    await stop();
    await _beacons.close();
    await _errors.close();
  }

  Map<String, Object?> buildBeacon() => {
    'a': Wire.appTag,
    'v': Wire.version,
    'id': identity.deviceId,
    'n': identity.name,
    'p': identity.platform.storageKey,
    'o': identity.osVersion,
    't': tcpPort,
    'k': identity.publicKeyBase64,
  };

  void _onSocketEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final Datagram? datagram = _socket?.receive();
    if (datagram == null) return;
    final DiscoveredPeer? peer = parseBeacon(
      utf8.decode(datagram.data, allowMalformed: true),
      address: datagram.address.address,
      selfId: identity.deviceId,
    );
    if (peer != null) _beacons.add(peer);
  }

  /// Parses one beacon packet. Returns null for foreign, own or malformed data.
  static DiscoveredPeer? parseBeacon(
    String payload, {
    required String address,
    required String selfId,
  }) {
    try {
      final Object? decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      final Map<String, Object?> data = Map<String, Object?>.from(decoded);
      if (data['a'] != Wire.appTag) return null;
      if ((data['v'] as num?)?.toInt() != Wire.version) return null;

      final String? id = data['id'] as String?;
      final String? key = data['k'] as String?;
      final String? name = data['n'] as String?;
      final int? tcpPort = (data['t'] as num?)?.toInt();
      if (id == null || id.isEmpty || id == selfId) return null;
      if (key == null || key.isEmpty) return null;
      if (tcpPort == null || tcpPort <= 0 || tcpPort > 65535) return null;

      return DiscoveredPeer(
        id: id,
        name: (name == null || name.isEmpty) ? 'Amethyst device' : name,
        platform: AppPlatformInfo.fromStorageKey(data['p'] as String?),
        osVersion: (data['o'] as String?) ?? '',
        address: address,
        port: tcpPort,
        publicKeyBase64: key,
        seenAt: DateTime.now(),
      );
    } on Object {
      return null;
    }
  }

  void _sendBeacon() {
    final RawDatagramSocket? socket = _socket;
    if (socket == null || !_running) return;
    final List<int> bytes = utf8.encode(jsonEncode(buildBeacon()));
    final Set<String> targets = {'255.255.255.255', '127.0.0.1'};
    _interfaceBroadcasts().then((List<String> addresses) {
      targets.addAll(addresses);
      if (!_running) return;
      for (final String target in targets) {
        try {
          final InternetAddress address = InternetAddress(target);
          socket.send(bytes, address, port);
          for (final int extra in extraTargets) {
            socket.send(bytes, address, extra);
          }
        } on Object {
          // A target can disappear when Wi-Fi changes; the others still send.
        }
      }
    });
  }

  static Future<List<String>> _interfaceBroadcasts() async {
    try {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final List<String> broadcasts = [];
      for (final NetworkInterface interface in interfaces) {
        for (final InternetAddress address in interface.addresses) {
          final List<String> parts = address.address.split('.');
          if (parts.length != 4) continue;
          parts[3] = '255';
          broadcasts.add(parts.join('.'));
        }
      }
      return broadcasts;
    } on Object {
      return const [];
    }
  }
}
