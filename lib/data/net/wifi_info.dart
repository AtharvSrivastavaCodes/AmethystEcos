/// Wi-Fi state reported by the platform network service.
enum WifiState {
  connected,
  disconnected,
  permissionDenied,
  unavailable,
  unknown,
}

/// Wi-Fi connection details read from the operating system.
///
/// The data comes from a small native channel on Linux (NetworkManager over
/// D-Bus), Windows (WLAN API) and Android (ConnectivityManager/WifiManager).
/// It is display-only diagnostics: device identity never depends on the SSID
/// or on any network address.
class WifiInfo {
  const WifiInfo({
    required this.available,
    required this.connected,
    required this.transport,
    required this.state,
    required this.permissionGranted,
    this.ssid,
    this.interfaceName,
    this.signalPercent,
    this.message,
  });

  const WifiInfo.unknown()
    : available = false,
      connected = false,
      transport = 'none',
      state = WifiState.unknown,
      permissionGranted = false,
      ssid = null,
      interfaceName = null,
      signalPercent = null,
      message = null;

  factory WifiInfo.fromMap(Map<Object?, Object?> raw) {
    final bool connected = _bool(raw['connected']);
    final bool available = _bool(raw['available']) || connected;
    final String transport = _string(raw['transport']) ?? 'none';
    final String? rawState = _string(raw['state']);
    final String? permission = _string(raw['permission']);
    final bool permissionGranted = permission != 'denied';

    WifiState state;
    switch (rawState) {
      case 'connected':
        state = WifiState.connected;
      case 'disconnected':
        state = WifiState.disconnected;
      case 'permissionDenied':
        state = WifiState.permissionDenied;
      case 'unavailable':
      case 'unsupported':
        state = WifiState.unavailable;
      default:
        if (connected) {
          state = WifiState.connected;
        } else if (!permissionGranted) {
          state = WifiState.permissionDenied;
        } else if (available) {
          state = WifiState.disconnected;
        } else {
          state = WifiState.unavailable;
        }
    }

    final int? signal = _int(raw['signal']);
    return WifiInfo(
      available: available,
      connected: connected,
      ssid: _string(raw['ssid']),
      interfaceName: _string(raw['interface']),
      transport: transport,
      signalPercent: signal?.clamp(0, 100),
      state: state,
      permissionGranted: permissionGranted,
      message: _string(raw['message']),
    );
  }

  /// True when a Wi-Fi adapter exists or an active transport is Wi-Fi.
  final bool available;
  final bool connected;
  final String? ssid;
  final String? interfaceName;
  final String transport;
  final int? signalPercent;
  final WifiState state;
  final bool permissionGranted;
  final String? message;

  bool get isWifi => connected || transport == 'wifi';

  bool get hasName {
    final String? value = ssid?.trim();
    return value != null && value.isNotEmpty;
  }

  bool get needsPermission =>
      state == WifiState.permissionDenied ||
      (state == WifiState.connected && !hasName && !permissionGranted);

  /// A short status for the Wireless card in Settings.
  String get label {
    switch (state) {
      case WifiState.connected:
        if (hasName) return 'Connected to Wi-Fi: $ssid';
        return needsPermission ||
                (message?.toLowerCase().contains('location') ?? false)
            ? 'Connected to Wi-Fi · name needs permission'
            : 'Connected to Wi-Fi · name unavailable';
      case WifiState.permissionDenied:
        return 'Wi-Fi name needs permission';
      case WifiState.disconnected:
        return available ? 'Wi-Fi is not connected' : 'Wi-Fi adapter not found';
      case WifiState.unavailable:
        return available ? 'Wi-Fi not connected' : 'Wi-Fi status unavailable';
      case WifiState.unknown:
        return 'Checking Wi-Fi…';
    }
  }

  /// One-line label for the network summary line.
  String get summaryLabel {
    if (state == WifiState.connected) {
      return hasName ? 'Wi-Fi: $ssid' : 'Wi-Fi connected';
    }
    if (state == WifiState.permissionDenied) {
      return 'Wi-Fi name needs permission';
    }
    if (transport == 'ethernet') return 'Ethernet';
    if (transport == 'cellular') return 'Mobile data';
    if (transport == 'vpn') return 'VPN';
    if (state == WifiState.disconnected && available) return 'Wi-Fi off';
    return '';
  }

  static bool _bool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) return value.toLowerCase() == 'true';
    return false;
  }

  static int? _int(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String? _string(Object? value) {
    if (value is! String) return null;
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
