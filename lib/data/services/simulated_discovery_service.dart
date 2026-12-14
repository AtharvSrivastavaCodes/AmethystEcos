import 'dart:async';

import '../../core/platform/app_platform.dart';
import '../models/ecosystem_device.dart';
import 'device_discovery_service.dart';

/// A discovery service that replays a fixed device catalogue.
///
/// It gives the UI realistic streaming data on every platform while the real
/// mDNS/UDP transport is not wired yet. Swap it for the real service in
/// `EcosystemController`.
class SimulatedDiscoveryService implements DeviceDiscoveryService {
  SimulatedDiscoveryService({
    List<EcosystemDevice>? catalogue,
    this.stepDelay = const Duration(milliseconds: 420),
    this.initialDelay = const Duration(milliseconds: 260),
  }) : _catalogue = catalogue ?? demoDevices();

  final List<EcosystemDevice> _catalogue;
  final Duration stepDelay;
  final Duration initialDelay;
  final StreamController<DiscoveryEvent> _events =
      StreamController<DiscoveryEvent>.broadcast();

  Timer? _timer;
  bool _scanning = false;

  @override
  Stream<DiscoveryEvent> get events => _events.stream;

  @override
  bool get isScanning => _scanning;

  @override
  Future<void> start() async {
    if (_scanning) return;
    _scanning = true;
    _events.add(const DiscoveryEvent.scanStarted());

    Timer(initialDelay, () {
      if (!_scanning) return;
      int index = 0;
      _timer = Timer.periodic(stepDelay, (timer) {
        if (!_scanning) {
          timer.cancel();
          return;
        }
        if (index < _catalogue.length) {
          _events.add(DiscoveryEvent.deviceFound(_catalogue[index]));
          index++;
        } else {
          timer.cancel();
          _scanning = false;
          _events.add(const DiscoveryEvent.scanFinished());
        }
      });
    });
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    if (_scanning) {
      _scanning = false;
      _events.add(const DiscoveryEvent.scanFinished());
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _events.close();
  }
}

/// Demo devices used by [SimulatedDiscoveryService].
List<EcosystemDevice> demoDevices() {
  return [
    EcosystemDevice(
      id: 'host',
      name: 'Amethyst Prime',
      platform: currentPlatform(),
      ipAddress: '192.168.1.10',
      status: DeviceStatus.online,
      signal: 1,
      role: 'Host',
      osVersion: '${currentPlatform().label} · this device',
      isHost: true,
      latencyMs: 2,
    ),
    const EcosystemDevice(
      id: 'win-01',
      name: 'Obsidian Forge',
      platform: AppPlatform.windows,
      ipAddress: '192.168.1.12',
      status: DeviceStatus.online,
      signal: 0.92,
      role: 'Render node',
      osVersion: 'Windows 11',
      latencyMs: 8,
    ),
    const EcosystemDevice(
      id: 'lin-01',
      name: 'Aurora Deb',
      platform: AppPlatform.linux,
      ipAddress: '192.168.1.14',
      status: DeviceStatus.online,
      signal: 0.78,
      role: 'Build node',
      osVersion: 'Ubuntu 24.04',
      latencyMs: 11,
    ),
    const EcosystemDevice(
      id: 'lin-02',
      name: 'Fedora Prism',
      platform: AppPlatform.linux,
      ipAddress: '192.168.1.15',
      status: DeviceStatus.idle,
      signal: 0.63,
      role: 'Storage',
      osVersion: 'Fedora 42',
      latencyMs: 19,
    ),
    const EcosystemDevice(
      id: 'and-01',
      name: 'Pocket Shard',
      platform: AppPlatform.android,
      ipAddress: '192.168.1.21',
      status: DeviceStatus.online,
      signal: 0.86,
      role: 'Companion',
      osVersion: 'Android 16',
      latencyMs: 14,
    ),
    const EcosystemDevice(
      id: 'and-02',
      name: 'Geode',
      platform: AppPlatform.android,
      ipAddress: '192.168.1.22',
      status: DeviceStatus.idle,
      signal: 0.54,
      role: 'Sensor hub',
      osVersion: 'Android 15',
      latencyMs: 27,
    ),
    const EcosystemDevice(
      id: 'win-02',
      name: 'Cobalt Rig',
      platform: AppPlatform.windows,
      ipAddress: '192.168.1.18',
      status: DeviceStatus.offline,
      signal: 0.21,
      role: 'Archive',
      osVersion: 'Windows 10',
      latencyMs: 0,
    ),
  ];
}
