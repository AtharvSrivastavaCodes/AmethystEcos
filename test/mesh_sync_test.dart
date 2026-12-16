import 'dart:io';

import 'package:amethystecos/data/models/chat_message.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/models/invitation.dart';
import 'package:amethystecos/data/net/lan_mesh.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Polls until [predicate] is true or the timeout expires.
Future<void> waitFor(
  bool Function() predicate, {
  String? reason,
  Duration timeout = const Duration(seconds: 12),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

void main() {
  late Directory dirA;
  late Directory dirB;
  late EcosystemController a;
  late EcosystemController b;
  late Map<String, LanMesh> meshes;
  late List<EcosystemController> controllers;

  Future<EcosystemController> start(Directory directory) async {
    final EcosystemController controller = EcosystemController(
      storageDirectory: directory,
      meshBuilder: (identity) {
        final LanMesh mesh = LanMesh(
          identity: identity,
          discoveryEnabled: false,
        );
        meshes[identity.deviceId] = mesh;
        return mesh;
      },
    );
    controllers.add(controller);
    await controller.initialize();
    return controller;
  }

  setUp(() async {
    dirA = await Directory.systemTemp.createTemp('amethyst_sync_a');
    dirB = await Directory.systemTemp.createTemp('amethyst_sync_b');
    meshes = {};
    controllers = [];
    a = await start(dirA);
    b = await start(dirB);

    // The device with the smaller ID always initiates, so connect that side.
    final EcosystemController dialer = a.deviceId.compareTo(b.deviceId) < 0
        ? a
        : b;
    final EcosystemController listener = identical(dialer, a) ? b : a;
    final LanMesh dialerMesh = meshes[dialer.deviceId]!;
    final int? port = meshes[listener.deviceId]?.port;
    expect(port, isNotNull);
    await dialerMesh.connectToEndpoint('127.0.0.1', port!);

    await waitFor(
      () =>
          a.isConnected(b.deviceId) &&
          b.isConnected(a.deviceId) &&
          a.deviceFor(b.deviceId) != null,
      reason: 'authenticated loopback connection',
    );
  });

  tearDown(() async {
    for (final EcosystemController controller in controllers) {
      controller.dispose();
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await dirA.delete(recursive: true);
    await dirB.delete(recursive: true);
  });

  test('invitation, acceptance, chat, ack and restart persistence', () async {
    final Ecosystem? created = await a.createEcosystem(
      name: 'Violet Nexus',
      deviceIds: [b.deviceId],
    );
    expect(created, isNotNull);
    final String ecosystemId = created!.id;

    await waitFor(
      () => b.incomingInvitations.isNotEmpty,
      reason: 'invitation to arrive',
    );
    final Invitation invitation = b.incomingInvitations.single;
    expect(invitation.ecosystemName, 'Violet Nexus');
    expect(invitation.fromDeviceId, a.deviceId);

    await b.acceptInvitation(invitation.id);

    await waitFor(
      () => a.ecosystemById(ecosystemId)?.contains(b.deviceId) ?? false,
      reason: 'membership update to reach the inviter',
    );
    expect(b.ecosystemById(ecosystemId)?.contains(b.deviceId), isTrue);
    expect(b.incomingInvitations, isEmpty);

    await a.openTable(ecosystemId);
    await b.openTable(ecosystemId);

    await b.sendMessage(ecosystemId, 'Hello from the other shard');
    await waitFor(
      () => a.messagesFor(ecosystemId).isNotEmpty,
      reason: 'message to arrive',
    );

    final ChatMessage received = a.messagesFor(ecosystemId).single;
    expect(received.body, 'Hello from the other shard');
    expect(received.senderId, b.deviceId);
    expect(received.mine, isFalse);

    await waitFor(
      () =>
          b.messagesFor(ecosystemId).isNotEmpty &&
          b.messagesFor(ecosystemId).single.status == MessageStatus.delivered,
      reason: 'delivery acknowledgement',
    );

    // Give the fire-and-forget state save a moment, then reload from disk.
    await Future<void>.delayed(const Duration(milliseconds: 400));

    final EcosystemController restarted = EcosystemController(
      storageDirectory: dirA,
      enableMesh: false,
    );
    controllers.add(restarted);
    await restarted.initialize();

    final Ecosystem? reloaded = restarted.ecosystemById(ecosystemId);
    expect(reloaded, isNotNull);
    expect(reloaded!.contains(restarted.deviceId), isTrue);
    expect(reloaded.contains(b.deviceId), isTrue);

    await restarted.openTable(ecosystemId);
    expect(
      restarted.messagesFor(ecosystemId).single.body,
      'Hello from the other shard',
    );
  });
}
