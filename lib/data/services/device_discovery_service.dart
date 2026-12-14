import 'dart:async';

import '../models/ecosystem_device.dart';

/// Events produced while scanning the local network.
enum DiscoveryEventType { scanStarted, deviceDiscovered, deviceLost, scanFinished }

class DiscoveryEvent {
  const DiscoveryEvent(this.type, {this.device});

  const DiscoveryEvent.scanStarted() : this(DiscoveryEventType.scanStarted);
  const DiscoveryEvent.scanFinished() : this(DiscoveryEventType.scanFinished);

  const DiscoveryEvent.deviceFound(EcosystemDevice device)
    : this(DiscoveryEventType.deviceDiscovered, device: device);

  const DiscoveryEvent.deviceLost(EcosystemDevice device)
    : this(DiscoveryEventType.deviceLost, device: device);

  final DiscoveryEventType type;
  final EcosystemDevice? device;
}

/// Contract for anything that can find AmethystEcos peers on the LAN.
///
/// A real implementation (mDNS `_amethyst._udp`, UDP broadcast or a socket
/// handshake) only has to implement this interface; the UI stays unchanged.
abstract interface class DeviceDiscoveryService {
  Stream<DiscoveryEvent> get events;

  bool get isScanning;

  /// Begin a scan. Later scans replace the result of earlier ones.
  Future<void> start();

  /// Stop the running scan, if any.
  Future<void> stop();

  Future<void> dispose();
}
