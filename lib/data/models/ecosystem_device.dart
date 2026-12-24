import 'package:flutter/foundation.dart';

import '../../core/platform/app_platform.dart';

/// Presence of a device on the local network.
enum DeviceStatus { online, idle, offline }

extension DeviceStatusInfo on DeviceStatus {
  String get label => switch (this) {
    DeviceStatus.online => 'Online',
    DeviceStatus.idle => 'Idle',
    DeviceStatus.offline => 'Offline',
  };
}

/// One device running Amethyst Ecos on the local network.
///
/// A device is only ever a discovery hint: [publicKeyBase64] and [id] are
/// checked against the key the device presents during the signed handshake
/// before it is trusted. The model is transport agnostic.
@immutable
class EcosystemDevice {
  const EcosystemDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.osVersion,
    required this.lastSeen,
    this.ipAddress,
    this.port,
    this.publicKeyBase64,
    this.isSelf = false,
  });

  final String id;
  final String name;
  final AppPlatform platform;
  final String osVersion;
  final DateTime lastSeen;

  /// Address and TCP port from the latest discovery beacon. Only used by the
  /// transport, never shown in normal screens.
  final String? ipAddress;
  final int? port;
  final String? publicKeyBase64;
  final bool isSelf;

  bool get isOnline =>
      isSelf || DateTime.now().difference(lastSeen).inSeconds < 15;

  DeviceStatus get status {
    if (isOnline) return DeviceStatus.online;
    if (DateTime.now().difference(lastSeen).inMinutes < 5) {
      return DeviceStatus.idle;
    }
    return DeviceStatus.offline;
  }

  EcosystemDevice copyWith({
    String? name,
    AppPlatform? platform,
    String? osVersion,
    DateTime? lastSeen,
    String? ipAddress,
    int? port,
    String? publicKeyBase64,
    bool? isSelf,
  }) {
    return EcosystemDevice(
      id: id,
      name: name ?? this.name,
      platform: platform ?? this.platform,
      osVersion: osVersion ?? this.osVersion,
      lastSeen: lastSeen ?? this.lastSeen,
      ipAddress: ipAddress ?? this.ipAddress,
      port: port ?? this.port,
      publicKeyBase64: publicKeyBase64 ?? this.publicKeyBase64,
      isSelf: isSelf ?? this.isSelf,
    );
  }
}

/// A discovered device as a map for the discovery service, kept separate from
/// the wire packet so the model stays free of JSON details.
class DiscoveredPeer {
  const DiscoveredPeer({
    required this.id,
    required this.name,
    required this.platform,
    required this.osVersion,
    required this.address,
    required this.port,
    required this.publicKeyBase64,
    required this.seenAt,
  });

  final String id;
  final String name;
  final AppPlatform platform;
  final String osVersion;
  final String address;
  final int port;
  final String publicKeyBase64;
  final DateTime seenAt;

  EcosystemDevice toDevice() {
    return EcosystemDevice(
      id: id,
      name: name,
      platform: platform,
      osVersion: osVersion,
      lastSeen: seenAt,
      ipAddress: address,
      port: port,
      publicKeyBase64: publicKeyBase64,
    );
  }
}
