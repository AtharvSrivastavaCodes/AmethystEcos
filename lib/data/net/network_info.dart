import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'wifi_info.dart';

export 'wifi_info.dart';

/// One local network interface and its addresses.
///
/// Dart's `dart:io` exposes interface names and addresses on every target
/// platform. Subnet masks and SSID come from the native network channel; the
/// hint broadcast address below assumes a /24 and is only used as a discovery
/// hint.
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
    this.wifi = const WifiInfo.unknown(),
    this.error,
  });

  final List<NetworkInterfaceInfo> interfaces;
  final DateTime checkedAt;
  final WifiInfo wifi;
  final String? error;

  String get summary {
    if (error != null) return 'Network unavailable';
    final String base;
    if (interfaces.isEmpty) {
      base = 'No active local network interface';
    } else {
      final int addresses = interfaces.fold<int>(
        0,
        (int total, NetworkInterfaceInfo item) =>
            total + item.ipv4.length + item.ipv6.length,
      );
      base =
          '${interfaces.length} interface${interfaces.length == 1 ? '' : 's'} · '
          '$addresses address${addresses == 1 ? '' : 'es'}';
    }
    final String wifiLabel = wifi.summaryLabel;
    return wifiLabel.isEmpty ? base : '$wifiLabel · $base';
  }
}

/// Cross-platform interface and Wi-Fi diagnostics.
///
/// Interface names and addresses are enumerated through `dart:io`. Wi-Fi
/// state, SSID and permission status come from the native channel
/// `io.amethystecos/network_info`, implemented in each platform runner.
abstract final class NetworkInfoService {
  static const MethodChannel channel = MethodChannel(
    'io.amethystecos/network_info',
  );

  static Future<NetworkSnapshot> snapshot() async {
    final WifiInfo wifi = await wifiInfo();
    if (kIsWeb) {
      return NetworkSnapshot(
        interfaces: const [],
        checkedAt: DateTime.now(),
        wifi: wifi,
      );
    }
    try {
      return NetworkSnapshot(
        interfaces: await _localInterfaces(),
        checkedAt: DateTime.now(),
        wifi: wifi,
      );
    } on Object catch (error) {
      return NetworkSnapshot(
        interfaces: const [],
        checkedAt: DateTime.now(),
        wifi: wifi,
        error: '$error',
      );
    }
  }

  static Future<List<NetworkInterfaceInfo>> _localInterfaces() async {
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
    return List<NetworkInterfaceInfo>.unmodifiable(result);
  }

  static WifiInfo _unavailableWifi(String message) => WifiInfo(
    available: false,
    connected: false,
    transport: 'none',
    state: WifiState.unavailable,
    permissionGranted: false,
    message: message,
  );

  /// Reads Wi-Fi details from the platform channel. Never throws: when the
  /// native channel is absent (for example in unit tests or web preview) it
  /// falls back to interface-only detection and reports that clearly.
  static Future<WifiInfo> wifiInfo() async {
    if (kIsWeb) {
      return _unavailableWifi('Browsers cannot read Wi-Fi details.');
    }
    try {
      final Map<Object?, Object?>? raw = await channel.invokeMethod('wifiInfo');
      if (raw == null) return _fallbackWifiInfo();
      return WifiInfo.fromMap(raw);
    } on MissingPluginException {
      return _fallbackWifiInfo();
    } on PlatformException catch (error) {
      return _unavailableWifi(
        error.message ?? 'The platform Wi-Fi service failed.',
      );
    } on Object catch (error) {
      return _unavailableWifi('$error');
    }
  }

  /// Asks Android for the runtime permission needed to show the Wi-Fi name.
  /// Windows and Linux answer true without a dialog.
  static Future<bool> requestWifiPermission() async {
    if (kIsWeb) return false;
    try {
      final bool? granted = await channel.invokeMethod<bool>(
        'requestWifiPermission',
      );
      return granted ?? false;
    } on MissingPluginException {
      return false;
    } on Object {
      return false;
    }
  }

  /// Fallback used when no native channel is registered. On Linux it can still
  /// detect a wireless interface through sysfs, but not the SSID.
  static WifiInfo _fallbackWifiInfo() {
    if (!kIsWeb && Platform.isLinux) {
      try {
        final Directory net = Directory('/sys/class/net');
        if (net.existsSync()) {
          for (final FileSystemEntity entity in net.listSync()) {
            final String name = entity.path.split(Platform.pathSeparator).last;
            if (name == 'lo') continue;
            final bool wireless =
                Directory('${entity.path}/wireless').existsSync() ||
                Directory('${entity.path}/phy80211').existsSync();
            if (!wireless) continue;
            final File stateFile = File('${entity.path}/operstate');
            final String state = stateFile.existsSync()
                ? stateFile.readAsStringSync().trim()
                : '';
            final bool up = state == 'up';
            return WifiInfo(
              available: true,
              connected: up,
              interfaceName: name,
              transport: up ? 'wifi' : 'none',
              state: up ? WifiState.connected : WifiState.disconnected,
              permissionGranted: true,
              message: up
                  ? 'Wi-Fi name is not available. Start NetworkManager to show it.'
                  : null,
            );
          }
        }
      } on Object {
        // Fall through to the generic unavailable result.
      }
    }
    return _unavailableWifi('Wi-Fi status is not available on this platform.');
  }

  /// Broadcast hints only need local interface addresses, so discovery does
  /// not call the native Wi-Fi channel every few seconds.
  static Future<List<String>> broadcastTargets() async {
    if (kIsWeb) return const [];
    try {
      final List<NetworkInterfaceInfo> interfaces = await _localInterfaces();
      return [
        for (final NetworkInterfaceInfo interface in interfaces)
          ...interface.broadcastHints,
      ];
    } on Object {
      return const [];
    }
  }

  /// Unicast addresses in the local /24 of each active IPv4 interface. Used
  /// as a fallback when a firewall drops inbound broadcast packets: the peer
  /// answers the outgoing unicast beacon, so the reply is part of that
  /// connection and can pass the firewall.
  static Future<List<String>> unicastProbeTargets() async {
    if (kIsWeb) return const [];
    try {
      final List<NetworkInterfaceInfo> interfaces = await _localInterfaces();
      final List<String> targets = [];
      int subnets = 0;
      for (final NetworkInterfaceInfo interface in interfaces) {
        if (subnets >= 3) break;
        final String name = interface.name.toLowerCase();
        if (name.startsWith('docker') ||
            name.startsWith('br-') ||
            name.startsWith('veth') ||
            name.startsWith('virbr') ||
            name.startsWith('vmnet') ||
            name.startsWith('vboxnet')) {
          continue;
        }
        bool addedSubnet = false;
        for (final String address in interface.ipv4) {
          if (address.startsWith('127.') || address.startsWith('169.254.')) {
            continue;
          }
          final List<String> parts = address.split('.');
          if (parts.length != 4) continue;
          final String prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
          if (!addedSubnet) {
            addedSubnet = true;
            subnets++;
          }
          for (int host = 1; host <= 254; host++) {
            final String target = '$prefix.$host';
            if (target != address) targets.add(target);
          }
        }
      }
      return targets;
    } on Object {
      return const [];
    }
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
