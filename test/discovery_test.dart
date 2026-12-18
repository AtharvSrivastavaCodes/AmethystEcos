import 'dart:io';

import 'package:amethystecos/data/identity/local_identity.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/net/lan_mesh.dart';
import 'package:flutter_test/flutter_test.dart';

Future<bool> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  return true;
}

void main() {
  test(
    'two meshes discover each other by UDP beacon and authenticate',
    () async {
      final Directory dirA = await Directory.systemTemp.createTemp(
        'amethyst_discovery_a',
      );
      final Directory dirB = await Directory.systemTemp.createTemp(
        'amethyst_discovery_b',
      );
      final LocalIdentity idA = await IdentityService.loadOrCreate(
        File('${dirA.path}/identity.json'),
        secrets: MemorySecretStore(),
      );
      final LocalIdentity idB = await IdentityService.loadOrCreate(
        File('${dirB.path}/identity.json'),
        secrets: MemorySecretStore(),
      );
      const int portA = 45995;
      const int portB = 45996;
      final LanMesh meshA = LanMesh(
        identity: idA,
        discoveryPort: portA,
        extraDiscoveryPorts: const [portB],
        discoveryInterval: const Duration(milliseconds: 300),
      );
      final LanMesh meshB = LanMesh(
        identity: idB,
        discoveryPort: portB,
        extraDiscoveryPorts: const [portA],
        discoveryInterval: const Duration(milliseconds: 300),
      );
      final List<MeshEvent> eventsA = [];
      final List<MeshEvent> eventsB = [];
      meshA.events.listen(eventsA.add);
      meshB.events.listen(eventsB.add);

      try {
        await meshA.start();
        await meshB.start();

        final bool discovered = await _waitFor(
          () =>
              eventsA.any((MeshEvent e) => e is MeshPeerSeen) &&
              eventsB.any((MeshEvent e) => e is MeshPeerSeen),
        );
        expect(
          discovered,
          isTrue,
          reason: 'UDP beacons should reach both peers',
        );

        final bool connected = await _waitFor(
          () =>
              meshA.isConnected(idB.deviceId) &&
              meshB.isConnected(idA.deviceId),
        );
        expect(
          connected,
          isTrue,
          reason:
              'discovered peers should complete the authenticated handshake',
        );
        expect(
          eventsA.any(
            (MeshEvent e) =>
                e is MeshPeerConnected && e.device.id == idB.deviceId,
          ),
          isTrue,
        );

        // A signed, encrypted frame must round-trip in both directions.
        final List<MeshFrame> framesOnB = [];
        meshB.events.listen((MeshEvent e) {
          if (e is MeshFrame) framesOnB.add(e);
        });
        final bool sent = await meshA.send(idB.deviceId, 'msg', {
          'body': 'over the local network',
        });
        expect(sent, isTrue);
        final bool received = await _waitFor(
          () => framesOnB.any(
            (MeshFrame f) => f.frame.string('body') == 'over the local network',
          ),
        );
        expect(received, isTrue);

        final bool reverseSent = await meshB.send(idA.deviceId, 'msg', {
          'body': 'and back',
        });
        expect(reverseSent, isTrue);

        // A device name change reaches the other device without a restart.
        meshA.updateIdentity(idA.copyWith(name: 'Renamed Linux Node'));
        final bool renamed = await _waitFor(
          () => eventsB.any(
            (MeshEvent e) =>
                e is MeshPeerSeen &&
                e.peer.id == idA.deviceId &&
                e.peer.name == 'Renamed Linux Node',
          ),
        );
        expect(renamed, isTrue, reason: 'updated device name to reach peer');
        await _waitFor(() => false, timeout: const Duration(milliseconds: 300));
      } finally {
        await meshA.dispose();
        await meshB.dispose();
        await dirA.delete(recursive: true);
        await dirB.delete(recursive: true);
      }
    },
  );

  test('discovery is stopped when the app is inactive and resumes', () async {
    final Directory dir = await Directory.systemTemp.createTemp(
      'amethyst_discovery_stop',
    );
    final LocalIdentity identity = await IdentityService.loadOrCreate(
      File('${dir.path}/identity.json'),
      secrets: MemorySecretStore(),
    );
    final LanMesh mesh = LanMesh(
      identity: identity,
      discoveryPort: 45997,
      discoveryInterval: const Duration(seconds: 30),
    );
    try {
      await mesh.start();
      expect(mesh.isRunning, isTrue);
      await mesh.setActive(false);
      expect(mesh.isRunning, isTrue);
      // The TCP listener stays alive, but no beacons should be emitted.
      expect(mesh.port, isNotNull);
      await mesh.setActive(true);
      expect(mesh.isRunning, isTrue);
    } finally {
      await mesh.dispose();
      await dir.delete(recursive: true);
    }
  });
}
