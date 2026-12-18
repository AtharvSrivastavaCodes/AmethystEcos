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
    this.netmasks = const {},
  });

  final String name;
  final List<String> ipv4;
  final List<String> ipv6;
  final List<String> broadcastHints;

  /// Netmask in dotted form, keyed by IPv4 address. Empty when the platform
  /// cannot report it; discovery then assumes a /24 for that interface.
  final Map<String, String> netmasks;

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
    final List<NetworkInterfaceInfo>? native = await _nativeInterfaces();
    if (native != null) return native;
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

  /// Reads real IPv4 netmasks and broadcast addresses from the native channel.
  /// Linux implements `interfaces`; other targets return not-implemented and
  /// keep the dart:io fallback above.
  static Future<List<NetworkInterfaceInfo>?> _nativeInterfaces() async {
    if (kIsWeb) return null;
    try {
      final Object? raw = await channel.invokeMethod<Object?>('interfaces');
      if (raw is! List) return null;
      final Map<String, _InterfaceBuilder> builders = {};
      final List<String> order = [];
      for (final Object? item in raw) {
        if (item is! Map) continue;
        final Map<Object?, Object?> data = Map<Object?, Object?>.from(item);
        final String? name = _string(data['name']);
        final String? address = _string(data['address']);
        if (name == null || address == null) continue;
        final _InterfaceBuilder builder = builders.putIfAbsent(name, () {
          order.add(name);
          return _InterfaceBuilder(name);
        });
        if (!builder.ipv4.contains(address)) builder.ipv4.add(address);
        final String? mask = _string(data['netmask']);
        if (mask != null) builder.netmasks[address] = mask;
        final String? broadcast = _string(data['broadcast']);
        if (broadcast != null && !builder.broadcasts.contains(broadcast)) {
          builder.broadcasts.add(broadcast);
        }
      }
      if (order.isEmpty) return null;

      final Map<String, List<String>> ipv6ByName = {};
      try {
        final List<NetworkInterface> dartInterfaces =
            await NetworkInterface.list(
              includeLoopback: false,
              includeLinkLocal: true,
            );
        for (final NetworkInterface interface in dartInterfaces) {
          final List<String> ipv6 = [
            for (final InternetAddress address in interface.addresses)
              if (address.type == InternetAddressType.IPv6) address.address,
          ];
          if (ipv6.isNotEmpty) ipv6ByName[interface.name] = ipv6;
        }
      } on Object {
        // IPv4 data from the native channel is still useful without IPv6.
      }

      final List<NetworkInterfaceInfo> result = [
        for (final String name in order)
          builders[name]!.build(ipv6ByName[name] ?? const []),
      ];
      result.sort((NetworkInterfaceInfo a, NetworkInterfaceInfo b) {
        final int byV4 = b.ipv4.length.compareTo(a.ipv4.length);
        return byV4 != 0 ? byV4 : a.name.compareTo(b.name);
      });
      return List<NetworkInterfaceInfo>.unmodifiable(result);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on Object {
      return null;
    }
  }

  static String? _string(Object? value) {
    if (value is! String) return null;
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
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

  /// Unicast addresses in the subnet of each active IPv4 interface. Used as
  /// a fallback when a firewall drops inbound broadcast packets: the peer
  /// answers the outgoing unicast beacon, so the reply is part of that
  /// connection and can pass the firewall.
  static Future<List<String>> unicastProbeTargets() async {
    if (kIsWeb) return const [];
    try {
      final List<NetworkInterfaceInfo> interfaces = await _localInterfaces();
      final List<String> targets = [];
      const int maxTargets = 1024;
      for (final NetworkInterfaceInfo interface in interfaces) {
        if (targets.length >= maxTargets) break;
        if (_isVirtualInterface(interface.name)) continue;
        for (final String address in interface.ipv4) {
          if (address.startsWith('127.') || address.startsWith('169.254.')) {
            continue;
          }
          final String mask = interface.netmasks[address] ?? '255.255.255.0';
          for (final String target in hostsInSubnet(address, mask)) {
            if (targets.length >= maxTargets) break;
            if (!targets.contains(target)) targets.add(target);
          }
        }
      }
      return targets;
    } on Object {
      return const [];
    }
  }

  /// Host addresses in the IPv4 subnet described by [address] and [netmask].
  /// Network and broadcast addresses are excluded. Subnets larger than 1024
  /// addresses are reduced to the /24 that contains [address] so discovery
  /// never floods a large network.
  static List<String> hostsInSubnet(String address, String netmask) {
    final int? ip = _parseIpv4(address);
    final int? mask = _parseIpv4(netmask);
    if (ip == null || mask == null) return const [];
    final int prefix = _prefixLength(mask);
    if (prefix < 0 || prefix > 30) return const [];
    final int hostBits = 32 - prefix;
    final int network = ip & mask;
    final int broadcast = network | (~mask & 0xFFFFFFFF);
    if ((1 << hostBits) > 1024) {
      final int localNetwork = ip & 0xFFFFFF00;
      return [
        for (int host = 1; host <= 254; host++)
          if ((localNetwork | host) != ip) _formatIpv4(localNetwork | host),
      ];
    }
    return [
      for (int candidate = network + 1; candidate < broadcast; candidate++)
        if (candidate != ip) _formatIpv4(candidate),
    ];
  }

  static bool _isVirtualInterface(String name) {
    final String value = name.toLowerCase();
    for (final String prefix in const [
      'docker',
      'br-',
      'veth',
      'virbr',
      'vmnet',
      'vboxnet',
      'tun',
      'tap',
      'wg',
      'zt',
      'tailscale',
      'podman',
      'cni',
      'flannel',
    ]) {
      if (value.startsWith(prefix)) return true;
    }
    return false;
  }

  static int? _parseIpv4(String value) {
    final List<String> parts = value.trim().split('.');
    if (parts.length != 4) return null;
    int result = 0;
    for (final String part in parts) {
      final int? octet = int.tryParse(part);
      if (octet == null || octet < 0 || octet > 255) return null;
      result = (result << 8) | octet;
    }
    return result;
  }

  static String _formatIpv4(int value) =>
      '${(value >> 24) & 0xFF}.${(value >> 16) & 0xFF}.'
      '${(value >> 8) & 0xFF}.${value & 0xFF}';

  static int _prefixLength(int mask) {
    int prefix = 0;
    int remaining = mask;
    while (remaining != 0) {
      if ((remaining & 0x80000000) == 0) return -1;
      prefix++;
      remaining = (remaining << 1) & 0xFFFFFFFF;
    }
    return prefix;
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

class _InterfaceBuilder {
  _InterfaceBuilder(this.name);

  final String name;
  final List<String> ipv4 = [];
  final List<String> broadcasts = [];
  final Map<String, String> netmasks = {};

  NetworkInterfaceInfo build(List<String> ipv6) {
    return NetworkInterfaceInfo(
      name: name,
      ipv4: List<String>.unmodifiable(ipv4),
      ipv6: List<String>.unmodifiable(ipv6),
      broadcastHints: List<String>.unmodifiable(broadcasts),
      netmasks: Map<String, String>.unmodifiable(netmasks),
    );
  }
}
