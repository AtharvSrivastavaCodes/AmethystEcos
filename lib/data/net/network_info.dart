import 'dart:io';

/// One local network interface and its addresses.
///
/// Dart's `dart:io` exposes interface names and addresses on every target
/// platform. Subnet masks, SSID and Wi-Fi connection state need native
/// platform APIs and are not available through this abstraction; the hint
/// broadcast address below assumes a /24 and is only used as a discovery hint.
class NetworkInterfaceInfo {
  const NetworkInterfaceInfo({
    required this.name,
    required this.ipv4,
    required this.ipv6,
    required this.broadcastHints,
  });

  final String name;
  final List<String> ipv4;
  final List<String> ipv6;
  final List<String> broadcastHints;

  String get label {
    if (ipv4.isNotEmpty) return ipv4.first;
    if (ipv6.isNotEmpty) return ipv6.first;
    return name;
  }
}

/// Result of inspecting the active local network interfaces.
class NetworkSnapshot {
  const NetworkSnapshot({
    required this.interfaces,
    required this.checkedAt,
    this.error,
  });

  final List<NetworkInterfaceInfo> interfaces;
  final DateTime checkedAt;
  final String? error;

  bool get hasNetwork => interfaces.isNotEmpty;

  String get summary {
    if (error != null) return 'Network unavailable';
    if (interfaces.isEmpty) return 'No active local network interface';
    final int addresses = interfaces.fold<int>(
      0,
      (int total, NetworkInterfaceInfo item) =>
          total + item.ipv4.length + item.ipv6.length,
    );
    return '${interfaces.length} interface${interfaces.length == 1 ? '' : 's'} · '
        '$addresses address${addresses == 1 ? '' : 'es'}';
  }
}

/// Cross-platform interface enumeration used for discovery diagnostics and
/// broadcast targets. Works through `dart:io` on Linux, Windows and Android.
abstract final class NetworkInfoService {
  static Future<NetworkSnapshot> snapshot() async {
    try {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: true,
      );
      final List<NetworkInterfaceInfo> result = [];
      for (final NetworkInterface interface in interfaces) {
        final List<String> ipv4 = [];
        final List<String> ipv6 = [];
        final List<String> broadcasts = [];
        for (final InternetAddress address in interface.addresses) {
          if (address.type == InternetAddressType.IPv4) {
            ipv4.add(address.address);
            final List<String> parts = address.address.split('.');
            if (parts.length == 4 && !address.isLoopback) {
              parts[3] = '255';
              broadcasts.add(parts.join('.'));
            }
          } else if (address.type == InternetAddressType.IPv6) {
            ipv6.add(address.address);
          }
        }
        result.add(
          NetworkInterfaceInfo(
            name: interface.name,
            ipv4: List<String>.unmodifiable(ipv4),
            ipv6: List<String>.unmodifiable(ipv6),
            broadcastHints: List<String>.unmodifiable(broadcasts),
          ),
        );
      }
      result.sort((NetworkInterfaceInfo a, NetworkInterfaceInfo b) {
        final int byV4 = b.ipv4.length.compareTo(a.ipv4.length);
        return byV4 != 0 ? byV4 : a.name.compareTo(b.name);
      });
      return NetworkSnapshot(
        interfaces: List<NetworkInterfaceInfo>.unmodifiable(result),
        checkedAt: DateTime.now(),
      );
    } on Object catch (error) {
      return NetworkSnapshot(
        interfaces: const [],
        checkedAt: DateTime.now(),
        error: '$error',
      );
    }
  }

  static Future<List<String>> broadcastTargets() async {
    final NetworkSnapshot current = await snapshot();
    return [
      for (final NetworkInterfaceInfo interface in current.interfaces)
        ...interface.broadcastHints,
    ];
  }

  /// Parses `host:port`, `[ipv6]:port` or a bare host when [defaultPort] is
  /// given. Returns null for invalid input.
  static ({String host, int port})? parseEndpoint(
    String input, {
    int? defaultPort,
  }) {
    final String value = input.trim();
    if (value.isEmpty) return null;
    String host;
    String? portText;
    if (value.startsWith('[')) {
      final int end = value.indexOf(']');
      if (end <= 1) return null;
      host = value.substring(1, end);
      final String rest = value.substring(end + 1);
      if (rest.startsWith(':')) portText = rest.substring(1);
    } else if (':'.allMatches(value).length == 1) {
      final int colon = value.indexOf(':');
      host = value.substring(0, colon);
      portText = value.substring(colon + 1);
    } else {
      host = value;
    }
    if (host.isEmpty) return null;
    final int? port = portText != null ? int.tryParse(portText) : defaultPort;
    if (port == null || port <= 0 || port > 65535) return null;
    return (host: host, port: port);
  }
}
