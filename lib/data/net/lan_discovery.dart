import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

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
  final Set<String> _loggedReplies = {};
  final Set<String> _loggedSendFailures = {};
  DateTime _lastProbe = DateTime.fromMillisecondsSinceEpoch(0);

  void _log(String message) => debugPrint('[amethystecos/discovery] $message');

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
      _socket!.listen(
        _onSocketEvent,
        onError: (Object error) => _log('browser/socket error: $error'),
        onDone: () {
          if (_running) _log('discovery socket closed unexpectedly');
        },
      );
      _running = true;
      _log('listening on port $_boundPort (tcp $tcpPort)');
      _sendBeacon();
      _timer = Timer.periodic(interval, (_) => _sendBeacon());
    } on Object catch (error) {
      _socket?.close();
      _socket = null;
      _boundPort = null;
      _running = false;
      _log('could not start on port $port: $error');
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
    _loggedReplies.clear();
    _loggedSendFailures.clear();
    _lastProbe = DateTime.fromMillisecondsSinceEpoch(0);
    _running = false;
  }

  /// Sends a beacon right away instead of waiting for the next interval.
  /// With [probe] true the unicast probe throttle is reset too, so a manual
  /// scan reaches peers right away even behind a firewall.
  void announceNow({bool probe = false}) {
    if (probe) _lastProbe = DateTime.fromMillisecondsSinceEpoch(0);
    _sendBeacon();
  }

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
      if (_loggedReplies.add(key)) {
        _log('answered beacon from ${address.address}:$targetPort');
      }
    } on Object catch (error) {
      // The sender may have gone away; the next beacon will try again.
      _reportSendFailure(key, '$error');
    }
  }

  void _reportSendFailure(String target, String reason) {
    if (!_loggedSendFailures.add(target)) return;
    _log('send to $target failed: $reason');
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
      final String? rawName = data['n'] as String?;
      final int? tcpPort = (data['t'] as num?)?.toInt();
      if (id == null || id.isEmpty || id == selfId) return null;
      // Device IDs are 128-bit base64url fingerprints; reject junk early so
      // malformed beacons cannot grow the known-device list.
      if (!RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(id)) return null;
      if (key == null || key.isEmpty) return null;
      if (tcpPort == null || tcpPort <= 0 || tcpPort > 65535) return null;
      List<int> keyBytes;
      try {
        keyBytes = base64Decode(key);
      } on Object {
        return null;
      }
      if (keyBytes.length != 32) return null;
      String name = (rawName ?? '')
          .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
          .trim();
      if (name.isEmpty) name = 'Amethyst device';
      if (name.length > 80) name = name.substring(0, 80);
      String os = ((data['o'] as String?) ?? '')
          .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')
          .trim();
      if (os.length > 80) os = os.substring(0, 80);

      return DiscoveredPeer(
        id: id,
        name: name,
        platform: AppPlatformInfo.fromStorageKey(data['p'] as String?),
        osVersion: os,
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
    unawaited(_broadcastBeacon());
  }

  Future<void> _broadcastBeacon() async {
    final RawDatagramSocket? socket = _socket;
    if (socket == null || !_running) return;
    final List<int> bytes = utf8.encode(jsonEncode(buildBeacon()));
    final Set<String> targets = {'255.255.255.255', '127.0.0.1'};
    final List<String> addresses = await NetworkInfoService.broadcastTargets();
    targets.addAll(addresses);
    if (!_running || _socket != socket) return;
    for (final String target in targets) {
      try {
        final InternetAddress address = InternetAddress(target);
        final int sent = socket.send(bytes, address, port);
        if (sent <= 0 && _running && _socket == socket) {
          _reportSendFailure(target, 'sent $sent bytes');
        }
        for (final int extra in extraTargets) {
          socket.send(bytes, address, extra);
        }
      } on Object catch (error) {
        // A target can disappear when Wi-Fi changes; the others still send.
        _reportSendFailure(target, '$error');
      }
    }
    // Linux and Windows firewalls often drop unsolicited inbound broadcasts.
    // A unicast probe makes each peer's answer part of an outgoing connection,
    // which the stateful firewall accepts. Run it at a slower pace than the
    // broadcast so the network is not flooded.
    if (Platform.isLinux || Platform.isWindows) {
      final DateTime now = DateTime.now();
      if (now.difference(_lastProbe) >= const Duration(seconds: 10)) {
        _lastProbe = now;
        await _sendUnicastProbes(socket, bytes);
      }
    }
  }

  Future<void> _sendUnicastProbes(
    RawDatagramSocket socket,
    List<int> bytes,
  ) async {
    final List<String> probes = await NetworkInfoService.unicastProbeTargets();
    if (!_running || _socket != socket) return;
    if (probes.isEmpty) {
      _log('no unicast probe targets (no active IPv4 subnet?)');
      return;
    }
    _log('sending unicast probes to ${probes.length} addresses');
    int sent = 0;
    for (int i = 0; i < probes.length; i++) {
      if (!_running || _socket != socket) return;
      final String target = probes[i];
      try {
        socket.send(bytes, InternetAddress(target), port);
        sent++;
      } on Object catch (error) {
        // One host can be unreachable; the others still get the probe.
        _reportSendFailure(target, '$error');
      }
      // Small batches avoid overflowing Wi-Fi driver queues.
      if (i % 16 == 15) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    }
    _log('sent $sent/${probes.length} unicast probes');
  }
}
