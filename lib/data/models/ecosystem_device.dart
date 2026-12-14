import 'package:flutter/foundation.dart';

import '../../core/platform/app_platform.dart';

/// Connection state of a device inside the local ecosystem.
enum DeviceStatus { online, idle, offline }

extension DeviceStatusInfo on DeviceStatus {
  String get label => switch (this) {
    DeviceStatus.online => 'Online',
    DeviceStatus.idle => 'Idle',
    DeviceStatus.offline => 'Offline',
  };
}

/// One device on the local Wi-Fi network.
///
/// The model is transport agnostic: mDNS, UDP broadcast or a manual pairing
/// code can all produce an [EcosystemDevice].
@immutable
class EcosystemDevice {
  const EcosystemDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.ipAddress,
    required this.status,
    required this.signal,
    required this.role,
    required this.osVersion,
    this.isHost = false,
    this.latencyMs = 0,
  });

  final String id;
  final String name;
  final AppPlatform platform;
  final String ipAddress;
  final DeviceStatus status;

  /// Signal quality in the range 0..1.
  final double signal;
  final String role;
  final String osVersion;
  final bool isHost;
  final int latencyMs;

  EcosystemDevice copyWith({DeviceStatus? status, double? signal, int? latencyMs}) {
    return EcosystemDevice(
      id: id,
      name: name,
      platform: platform,
      ipAddress: ipAddress,
      status: status ?? this.status,
      signal: signal ?? this.signal,
      role: role,
      osVersion: osVersion,
      isHost: isHost,
      latencyMs: latencyMs ?? this.latencyMs,
    );
  }
}
