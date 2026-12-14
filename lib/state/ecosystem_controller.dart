import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/models/ecosystem.dart';
import '../data/models/ecosystem_device.dart';
import '../data/services/device_discovery_service.dart';
import '../data/services/simulated_discovery_service.dart';

enum ScanPhase { idle, scanning, complete }

/// Single source of truth for the ecosystem state.
///
/// The UI only talks to this controller, so a new transport or a persistence
/// layer can be added without touching any widget.
class EcosystemController extends ChangeNotifier {
  EcosystemController({DeviceDiscoveryService? discoveryService})
    : _discovery = discoveryService ?? SimulatedDiscoveryService() {
    _subscription = _discovery.events.listen(_onDiscoveryEvent);
    _devices = List<EcosystemDevice>.of(demoDevices());
  }

  final DeviceDiscoveryService _discovery;
  late final StreamSubscription<DiscoveryEvent> _subscription;

  final Ecosystem ecosystem = Ecosystem.demo();

  List<EcosystemDevice> _devices = const [];
  ScanPhase _phase = ScanPhase.complete;
  DateTime? _lastScan;
  bool _autoScan = true;
  bool _motionEnabled = true;
  bool _notificationsEnabled = false;

  List<EcosystemDevice> get devices => List<EcosystemDevice>.unmodifiable(_devices);
  ScanPhase get phase => _phase;
  bool get isScanning => _phase == ScanPhase.scanning;
  DateTime? get lastScan => _lastScan;
  bool get autoScan => _autoScan;
  bool get motionEnabled => _motionEnabled;
  bool get notificationsEnabled => _notificationsEnabled;

  EcosystemDevice? get host {
    for (final device in _devices) {
      if (device.isHost) return device;
    }
    return null;
  }

  int get onlineCount =>
      _devices.where((device) => device.status != DeviceStatus.offline).length;

  int get platformCount =>
      _devices.map((device) => device.platform).toSet().length;

  double get averageSignal {
    if (_devices.isEmpty) return 0;
    final total = _devices.fold<double>(0, (sum, d) => sum + d.signal);
    return total / _devices.length;
  }

  /// Start a new scan. The previous results are cleared first.
  Future<void> scan() async {
    if (isScanning) return;
    _devices = const [];
    _phase = ScanPhase.scanning;
    notifyListeners();
    await _discovery.start();
  }

  Future<void> stopScan() async {
    if (!isScanning) return;
    await _discovery.stop();
    _phase = ScanPhase.complete;
    notifyListeners();
  }

  void setAutoScan(bool value) {
    if (_autoScan == value) return;
    _autoScan = value;
    notifyListeners();
  }

  void setMotionEnabled(bool value) {
    if (_motionEnabled == value) return;
    _motionEnabled = value;
    notifyListeners();
  }

  void setNotificationsEnabled(bool value) {
    if (_notificationsEnabled == value) return;
    _notificationsEnabled = value;
    notifyListeners();
  }

  void _onDiscoveryEvent(DiscoveryEvent event) {
    switch (event.type) {
      case DiscoveryEventType.scanStarted:
        _phase = ScanPhase.scanning;
        _devices = const [];
      case DiscoveryEventType.deviceDiscovered:
        final device = event.device;
        if (device != null) {
          _devices = [..._devices, device];
        }
      case DiscoveryEventType.deviceLost:
        final device = event.device;
        if (device != null) {
          _devices = _devices.where((d) => d.id != device.id).toList();
        }
      case DiscoveryEventType.scanFinished:
        _phase = ScanPhase.complete;
        _lastScan = DateTime.now();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription.cancel();
    _discovery.dispose();
    super.dispose();
  }
}

/// Provides the controller to the widget tree and rebuilds on change.
class EcosystemScope extends InheritedNotifier<EcosystemController> {
  const EcosystemScope({
    super.key,
    required EcosystemController controller,
    required super.child,
  }) : super(notifier: controller);

  static EcosystemController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<EcosystemScope>();
    assert(scope?.notifier != null, 'No EcosystemScope above this widget.');
    return scope!.notifier!;
  }

  /// Reads the controller without subscribing to rebuilds.
  static EcosystemController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<EcosystemScope>();
    assert(scope?.notifier != null, 'No EcosystemScope above this widget.');
    return scope!.notifier!;
  }
}
