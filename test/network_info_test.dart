import 'package:amethystecos/data/net/network_info.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final MethodChannel channel = NetworkInfoService.channel;

  void mockWifi(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('WifiInfo', () {
    test('parses a connected Wi-Fi report', () {
      final WifiInfo info = WifiInfo.fromMap({
        'available': true,
        'connected': true,
        'ssid': 'Home Lab',
        'interface': 'wlan0',
        'signal': 150,
        'transport': 'wifi',
        'permission': 'granted',
        'state': 'connected',
      });
      expect(info.available, isTrue);
      expect(info.connected, isTrue);
      expect(info.ssid, 'Home Lab');
      expect(info.interfaceName, 'wlan0');
      expect(info.signalPercent, 100);
      expect(info.transport, 'wifi');
      expect(info.state, WifiState.connected);
      expect(info.permissionGranted, isTrue);
      expect(info.needsPermission, isFalse);
      expect(info.label, 'Connected to Wi-Fi: Home Lab');
      expect(info.summaryLabel, 'Wi-Fi: Home Lab');
    });

    test('reports a missing permission without throwing', () {
      final WifiInfo info = WifiInfo.fromMap({
        'available': true,
        'connected': true,
        'transport': 'wifi',
        'permission': 'denied',
        'state': 'connected',
        'message': 'Allow nearby Wi-Fi permission to show the Wi-Fi name.',
      });
      expect(info.needsPermission, isTrue);
      expect(info.hasName, isFalse);
      expect(info.label, 'Connected to Wi-Fi · name needs permission');
      expect(info.summaryLabel, 'Wi-Fi connected');
    });

    test('handles null and malformed fields', () {
      final WifiInfo info = WifiInfo.fromMap(const {
        'available': null,
        'connected': 'false',
        'ssid': '   ',
        'signal': 'not-a-number',
        'transport': null,
        'state': 'unknown-state',
        'permission': null,
      });
      expect(info.available, isFalse);
      expect(info.connected, isFalse);
      expect(info.ssid, isNull);
      expect(info.signalPercent, isNull);
      expect(info.transport, 'none');
      expect(info.state, WifiState.unavailable);
      expect(info.needsPermission, isFalse);
    });

    test('maps wired and disconnected states', () {
      final WifiInfo wired = WifiInfo.fromMap(const {
        'available': true,
        'connected': false,
        'transport': 'ethernet',
        'state': 'disconnected',
        'permission': 'granted',
      });
      expect(wired.label, 'Wi-Fi is not connected');
      expect(wired.summaryLabel, 'Ethernet');

      final WifiInfo permission = WifiInfo.fromMap(const {
        'available': true,
        'connected': false,
        'transport': 'none',
        'state': 'permissionDenied',
        'permission': 'denied',
        'message': 'Allow permission.',
      });
      expect(permission.needsPermission, isTrue);
      expect(permission.label, 'Wi-Fi name needs permission');
    });
  });

  group('NetworkInfoService', () {
    test('reads native Wi-Fi data into the network snapshot', () async {
      mockWifi((MethodCall call) async {
        if (call.method == 'interfaces') {
          return <Object?>[
            {
              'name': 'wlan0',
              'address': '192.168.1.20',
              'netmask': '255.255.255.0',
              'broadcast': '192.168.1.255',
            },
          ];
        }
        expect(call.method, 'wifiInfo');
        return {
          'available': true,
          'connected': true,
          'ssid': 'LabNet',
          'interface': 'wlan0',
          'signal': 80,
          'transport': 'wifi',
          'permission': 'granted',
          'state': 'connected',
        };
      });

      final NetworkSnapshot snapshot = await NetworkInfoService.snapshot();
      expect(snapshot.wifi.ssid, 'LabNet');
      expect(snapshot.wifi.state, WifiState.connected);
      expect(snapshot.error, isNull);
      expect(snapshot.summary, contains('Wi-Fi: LabNet'));
    });

    test('falls back cleanly when the native channel is absent', () async {
      final WifiInfo info = await NetworkInfoService.wifiInfo();
      expect(info.state, isNot(WifiState.unknown));
      expect(info.message, isNotNull);
      expect(info.needsPermission, isFalse);
    });

    test('surfaces a platform error as unavailable Wi-Fi', () async {
      mockWifi((MethodCall call) async {
        throw PlatformException(code: 'Error', message: 'WLAN service failed');
      });
      final WifiInfo info = await NetworkInfoService.wifiInfo();
      expect(info.state, WifiState.unavailable);
      expect(info.message, 'WLAN service failed');
      expect(info.connected, isFalse);
    });

    test('requests the Wi-Fi permission through the channel', () async {
      bool requested = false;
      mockWifi((MethodCall call) async {
        expect(call.method, 'requestWifiPermission');
        requested = true;
        return true;
      });
      expect(await NetworkInfoService.requestWifiPermission(), isTrue);
      expect(requested, isTrue);
    });

    test('returns false when requesting permission fails', () async {
      mockWifi((MethodCall call) async {
        throw PlatformException(code: 'Denied');
      });
      expect(await NetworkInfoService.requestWifiPermission(), isFalse);
    });

    test(
      'uses native netmasks for broadcast and unicast probe targets',
      () async {
        mockWifi((MethodCall call) async {
          if (call.method == 'interfaces') {
            return <Object?>[
              {
                'name': 'docker0',
                'address': '172.17.0.1',
                'netmask': '255.255.0.0',
                'broadcast': '172.17.255.255',
              },
              {
                'name': 'wlan0',
                'address': '10.20.0.5',
                'netmask': '255.255.254.0',
                'broadcast': '10.20.1.255',
              },
            ];
          }
          return {
            'available': true,
            'connected': true,
            'ssid': 'LabNet',
            'transport': 'wifi',
            'state': 'connected',
          };
        });

        final NetworkSnapshot snapshot = await NetworkInfoService.snapshot();
        final List<NetworkInterfaceInfo> wifis = snapshot.interfaces
            .where((NetworkInterfaceInfo item) => item.name == 'wlan0')
            .toList();
        expect(wifis, isNotEmpty);
        final NetworkInterfaceInfo wifi = wifis.first;
        expect(wifi.netmasks['10.20.0.5'], '255.255.254.0');
        expect(wifi.broadcastHints, contains('10.20.1.255'));

        final List<String> probes =
            await NetworkInfoService.unicastProbeTargets();
        expect(probes, contains('10.20.0.1'));
        expect(probes, contains('10.20.1.254'));
        expect(probes, isNot(contains('10.20.0.5')));
        expect(probes, isNot(contains('10.20.0.0')));
        expect(probes, isNot(contains('10.20.1.255')));
        // Virtual bridge interfaces are not flooded with probes.
        expect(probes.where((String p) => p.startsWith('172.17.')), isEmpty);
      },
    );
  });

  group('hostsInSubnet', () {
    test('enumerates a /24 and excludes network, broadcast and self', () {
      final List<String> hosts = NetworkInfoService.hostsInSubnet(
        '192.168.1.38',
        '255.255.255.0',
      );
      expect(hosts.length, 253);
      expect(hosts, contains('192.168.1.1'));
      expect(hosts, contains('192.168.1.254'));
      expect(hosts, isNot(contains('192.168.1.38')));
      expect(hosts, isNot(contains('192.168.1.0')));
      expect(hosts, isNot(contains('192.168.1.255')));
    });

    test('uses the real netmask for a /23 subnet', () {
      final List<String> hosts = NetworkInfoService.hostsInSubnet(
        '10.0.0.5',
        '255.255.254.0',
      );
      expect(hosts.length, 509);
      expect(hosts, contains('10.0.0.1'));
      expect(hosts, contains('10.0.1.254'));
      expect(hosts, isNot(contains('10.0.0.0')));
      expect(hosts, isNot(contains('10.0.1.255')));
      expect(hosts, isNot(contains('10.0.0.5')));
    });

    test('limits a large subnet to the local /24', () {
      final List<String> hosts = NetworkInfoService.hostsInSubnet(
        '10.1.2.3',
        '255.255.0.0',
      );
      expect(hosts.length, 253);
      expect(hosts.every((String h) => h.startsWith('10.1.2.')), isTrue);
      expect(hosts, isNot(contains('10.1.2.3')));
    });

    test('rejects malformed addresses and masks', () {
      expect(NetworkInfoService.hostsInSubnet('bad', '255.255.255.0'), isEmpty);
      expect(
        NetworkInfoService.hostsInSubnet('10.0.0.5', '255.0.255.0'),
        isEmpty,
      );
      expect(
        NetworkInfoService.hostsInSubnet('10.0.0.5', '255.255.255.255'),
        isEmpty,
      );
    });
  });

  group('parseEndpoint', () {
    test('accepts host, IPv4 and bracketed IPv6 forms', () {
      expect(NetworkInfoService.parseEndpoint('192.168.1.24:45123'), (
        host: '192.168.1.24',
        port: 45123,
      ));
      expect(
        NetworkInfoService.parseEndpoint('desktop.local', defaultPort: 9),
        (host: 'desktop.local', port: 9),
      );
      expect(NetworkInfoService.parseEndpoint('[fe80::1]:5000'), (
        host: 'fe80::1',
        port: 5000,
      ));
      expect(NetworkInfoService.parseEndpoint(''), isNull);
      expect(NetworkInfoService.parseEndpoint('host:99999'), isNull);
    });
  });
}
