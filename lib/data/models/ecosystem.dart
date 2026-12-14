import 'package:flutter/foundation.dart';

/// The local library of devices that share one Wi-Fi network.
@immutable
class Ecosystem {
  const Ecosystem({
    required this.name,
    required this.networkName,
    required this.subnet,
    required this.passphrase,
    required this.health,
    required this.uptime,
    required this.latencyMs,
  });

  final String name;
  final String networkName;
  final String subnet;
  final String passphrase;

  /// Network health in the range 0..1.
  final double health;
  final Duration uptime;
  final int latencyMs;

  /// Placeholder ecosystem used until pairing and storage are implemented.
  factory Ecosystem.demo() {
    return const Ecosystem(
      name: 'Violet Nexus',
      networkName: 'Amethyst-Mesh-5G',
      subnet: '192.168.1.0/24',
      passphrase: 'shard-warden-42',
      health: 0.96,
      uptime: Duration(hours: 12, minutes: 48),
      latencyMs: 6,
    );
  }
}
