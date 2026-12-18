import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/platform/app_platform.dart';
import '../identity/local_identity.dart';
import '../models/ecosystem_device.dart';
import 'network_info.dart';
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

  LocalIdentity identity;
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
  final Map<String, DateTime> _lastReply = {};
  DateTime _lastProbe = DateTime.fromMillisecondsSinceEpoch(0);

  Stream<DiscoveredPeer> get beacons => _beacons.stream;
  Stream<String> get errors => _errors.stream;
  bool get isRunning => _running;
  int? get boundPort => _boundPort;

  /// Updates the identity that is sent in later beacons, for example after
  /// the user changes the device name during onboarding or in Settings.
  void updateIdentity(LocalIdentity value) => identity = value;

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
      _socket?.close();
      _socket = null;
      _boundPort = null;
      _running = false;
      if (!_errors.isClosed) {
        _errors.add('Discovery could not start: $error');
      }
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
    _lastReply.clear();
    _lastProbe = DateTime.fromMillisecondsSinceEpoch(0);
    _running = false;
  }

  /// Sends a beacon right away instead of waiting for the next interval.
  void announceNow() => _sendBeacon();

  Future<void> dispose() async {
    await stop();
    await _beacons.close();
    await _errors.close();
  }

  Map<String, Object?> buildBeacon({bool reply = false}) => {
    'a': Wire.appTag,
    'v': Wire.version,
    'id': identity.deviceId,
    'n': identity.name,
    'p': identity.platform.storageKey,
    'o': identity.osVersion,
    't': tcpPort,
    'k': identity.publicKeyBase64,
    if (reply) 'r': true,
  };

  void _onSocketEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final Datagram? datagram = _socket?.receive();
    if (datagram == null) return;
    final String payload = utf8.decode(datagram.data, allowMalformed: true);
    final DiscoveredPeer? peer = parseBeacon(
      payload,
      address: datagram.address.address,
      selfId: identity.deviceId,
    );
    if (peer == null) return;
    _beacons.add(peer);
    if (!_isReply(payload)) {
      // Answer every beacon with a direct unicast beacon. On systems whose
      // firewall drops unsolicited inbound broadcasts, this reply belongs to
      // the outgoing broadcast and can still reach the sender.
      _sendReply(datagram.address, datagram.port);
    }
  }

  static bool _isReply(String payload) {
    try {
      final Object? decoded = jsonDecode(payload);
      return decoded is Map && decoded['r'] == true;
    } on Object {
      return false;
    }
  }

  void _sendReply(InternetAddress address, int targetPort) {
    final RawDatagramSocket? socket = _socket;
    if (socket == null || !_running || targetPort <= 0) return;
    final String key = '${address.address}:$targetPort';
    final DateTime now = DateTime.now();
    final DateTime? last = _lastReply[key];
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 400)) {
      return;
    }
    _lastReply[key] = now;
    try {
      final List<int> bytes = utf8.encode(jsonEncode(buildBeacon(reply: true)));
      socket.send(bytes, address, targetPort);
    } on Object {
      // The sender may have gone away; the next beacon will try again.
    }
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
    NetworkInfoService.broadcastTargets().then((List<String> addresses) {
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
      // Linux firewalls often drop unsolicited inbound broadcasts. A unicast
      // probe makes each peer's answer part of an outgoing connection, which
      // the firewall accepts. Run it at a slower pace than the broadcast.
      if (Platform.isLinux) {
        final DateTime now = DateTime.now();
        if (now.difference(_lastProbe) >= const Duration(seconds: 10)) {
          _lastProbe = now;
          NetworkInfoService.unicastProbeTargets().then((List<String> probes) {
            if (!_running) return;
            for (final String target in probes) {
              try {
                socket.send(bytes, InternetAddress(target), port);
              } on Object {
                // One host can be unreachable; the others still get the probe.
              }
            }
          });
        }
      }
    });
  }
}
