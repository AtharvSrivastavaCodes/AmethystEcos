import 'dart:io';

import 'package:amethystecos/core/platform/app_platform.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/models/chat_message.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/models/invitation.dart';
import 'package:amethystecos/data/net/lan_mesh.dart';
import 'package:amethystecos/data/net/protocol.dart';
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
  late Map<String, MemorySecretStore> stores;
  late List<EcosystemController> controllers;

  Future<EcosystemController> start(Directory directory) async {
    final MemorySecretStore store = stores.putIfAbsent(
      directory.path,
      MemorySecretStore.new,
    );
    final EcosystemController controller = EcosystemController(
      storageDirectory: directory,
      secretStore: store,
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

  Future<void> connect(EcosystemController x, EcosystemController y) async {
    // The device with the smaller ID always initiates, so connect that side.
    final EcosystemController dialer = x.deviceId.compareTo(y.deviceId) < 0
        ? x
        : y;
    final EcosystemController listener = identical(dialer, x) ? y : x;
    final LanMesh dialerMesh = meshes[dialer.deviceId]!;
    final int? port = meshes[listener.deviceId]?.port;
    expect(port, isNotNull);
    await dialerMesh.connectToEndpoint('127.0.0.1', port!);

    await waitFor(
      () =>
          x.isConnected(y.deviceId) &&
          y.isConnected(x.deviceId) &&
          x.deviceFor(y.deviceId) != null,
      reason: 'authenticated loopback connection',
    );
  }

  setUp(() async {
    dirA = await Directory.systemTemp.createTemp('amethyst_sync_a');
    dirB = await Directory.systemTemp.createTemp('amethyst_sync_b');
    meshes = {};
    stores = {};
    controllers = [];
    a = await start(dirA);
    b = await start(dirB);
    await connect(a, b);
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
      secretStore: stores[dirA.path],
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

  test('a message written offline syncs after reconnect without duplicates', () async {
    final Ecosystem? created = await a.createEcosystem(
      name: 'Sync Lab',
      deviceIds: [b.deviceId],
    );
    final String ecosystemId = created!.id;
    final String bId = b.deviceId;

    await waitFor(() => b.incomingInvitations.isNotEmpty);
    await b.acceptInvitation(b.incomingInvitations.single.id);
    await waitFor(() => a.ecosystemById(ecosystemId)?.contains(bId) ?? false);

    // B goes offline.
    b.dispose();
    controllers.remove(b);
    await waitFor(() => !a.isConnected(bId), reason: 'b disconnected');
    await Future<void>.delayed(const Duration(milliseconds: 250));

    // B starts without networking and writes a message.
    final EcosystemController offline = EcosystemController(
      storageDirectory: dirB,
      secretStore: stores[dirB.path],
      enableMesh: false,
    );
    controllers.add(offline);
    await offline.initialize();
    expect(offline.ecosystemById(ecosystemId), isNotNull);
    await offline.sendMessage(ecosystemId, 'Written while offline');
    expect(offline.messagesFor(ecosystemId).last.status, MessageStatus.queued);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    offline.dispose();
    controllers.remove(offline);
    await Future<void>.delayed(const Duration(milliseconds: 250));

    // B returns with networking. The sync exchange pushes the missing message.
    final EcosystemController online = await start(dirB);
    await connect(a, online);
    await a.openTable(ecosystemId);
    await online.openTable(ecosystemId);

    await waitFor(
      () => a
          .messagesFor(ecosystemId)
          .any((ChatMessage m) => m.body == 'Written while offline'),
      reason: 'offline message to sync to A',
    );
    await waitFor(
      () => online
          .messagesFor(ecosystemId)
          .any((ChatMessage m) => m.status == MessageStatus.delivered),
      reason: 'delivery ack after sync',
    );
    expect(
      a
          .messagesFor(ecosystemId)
          .where((ChatMessage m) => m.body == 'Written while offline')
          .length,
      1,
    );
    expect(
      online
          .messagesFor(ecosystemId)
          .where((ChatMessage m) => m.body == 'Written while offline')
          .length,
      1,
    );
  });

  test('manual connect works when the larger device ID dials', () async {
    final Directory dirC = await Directory.systemTemp.createTemp(
      'amethyst_sync_c',
    );
    final Directory dirD = await Directory.systemTemp.createTemp(
      'amethyst_sync_d',
    );
    final EcosystemController c = await start(dirC);
    final EcosystemController d = await start(dirD);
    try {
      final EcosystemController bigger = c.deviceId.compareTo(d.deviceId) > 0
          ? c
          : d;
      final EcosystemController smaller = identical(bigger, c) ? d : c;
      final int? port = meshes[smaller.deviceId]?.port;
      expect(port, isNotNull);
      await meshes[bigger.deviceId]!.connectToEndpoint('127.0.0.1', port!);
      await waitFor(
        () =>
            c.isConnected(d.deviceId) &&
            d.isConnected(c.deviceId) &&
            c.deviceFor(d.deviceId) != null,
        reason: 'manual connection from the larger device ID',
      );
    } finally {
      c.dispose();
      d.dispose();
      controllers.remove(c);
      controllers.remove(d);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await dirC.delete(recursive: true);
      await dirD.delete(recursive: true);
    }
  });

  test(
    'a device without an invitation cannot join by sending inviteAccept',
    () async {
      final Ecosystem? created = await a.createEcosystem(
        name: 'Private Table',
        deviceIds: const [],
      );
      final String ecosystemId = created!.id;
      expect(a.ecosystemById(ecosystemId)!.contains(b.deviceId), isFalse);

      final bool sent = await meshes[b.deviceId]!.send(
        a.deviceId,
        'inviteAccept',
        {
          'invitationId': 'inv_forged',
          'ecosystemId': ecosystemId,
          'member': {
            'deviceId': b.deviceId,
            'name': b.deviceName,
            'platform': b.devicePlatform.storageKey,
            'joinedAt': DateTime.now().millisecondsSinceEpoch,
          },
        },
      );
      expect(sent, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(a.ecosystemById(ecosystemId)!.contains(b.deviceId), isFalse);
    },
  );

  test('a non-creator cannot add members through a membership frame', () async {
    final Ecosystem? created = await a.createEcosystem(
      name: 'Guarded Table',
      deviceIds: [b.deviceId],
    );
    final String ecosystemId = created!.id;
    await waitFor(() => b.incomingInvitations.isNotEmpty);
    await b.acceptInvitation(b.incomingInvitations.single.id);
    await waitFor(
      () => a.ecosystemById(ecosystemId)?.contains(b.deviceId) ?? false,
    );

    final Ecosystem current = a.ecosystemById(ecosystemId)!;
    final Map<String, Object?> forged = current.toJson();
    forged['revision'] = current.revision + 1;
    forged['members'] = [
      for (final EcosystemMember member in current.members) member.toJson(),
      {
        'deviceId': 'intruder_device',
        'name': 'Intruder',
        'platform': 'windows',
        'joinedAt': DateTime.now().millisecondsSinceEpoch,
      },
    ];
    final bool sent = await meshes[b.deviceId]!.send(
      a.deviceId,
      'membership',
      forged,
    );
    expect(sent, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(a.ecosystemById(ecosystemId)!.contains('intruder_device'), isFalse);
  });

  test(
    'a member rename reaches the creator and keeps the membership',
    () async {
      final Ecosystem? created = await a.createEcosystem(
        name: 'Rename Table',
        deviceIds: [b.deviceId],
      );
      final String ecosystemId = created!.id;
      await waitFor(() => b.incomingInvitations.isNotEmpty);
      await b.acceptInvitation(b.incomingInvitations.single.id);
      await waitFor(
        () => a.ecosystemById(ecosystemId)?.contains(b.deviceId) ?? false,
      );

      final String bId = b.deviceId;
      expect(await b.renameDevice('Renamed Phone'), isTrue);
      await waitFor(
        () =>
            a.ecosystemById(ecosystemId)?.member(bId)?.name == 'Renamed Phone',
        reason: 'renamed member to reach the creator',
      );
      expect(a.ecosystemById(ecosystemId)!.contains(bId), isTrue);
    },
  );

  test(
    'a regular member cannot remove this device with a membership frame',
    () async {
      final Ecosystem? created = await a.createEcosystem(
        name: 'Stable Table',
        deviceIds: [b.deviceId],
      );
      final String ecosystemId = created!.id;
      await waitFor(() => b.incomingInvitations.isNotEmpty);
      await b.acceptInvitation(b.incomingInvitations.single.id);
      await waitFor(
        () => a.ecosystemById(ecosystemId)?.contains(b.deviceId) ?? false,
      );

      final Ecosystem current = b.ecosystemById(ecosystemId)!;
      final Map<String, Object?> forged = current.toJson();
      forged['revision'] = current.revision + 1;
      forged['members'] = [
        for (final EcosystemMember member in current.members)
          if (member.deviceId == b.deviceId) member.toJson(),
      ];
      final bool sent = await meshes[b.deviceId]!.send(
        a.deviceId,
        'membership',
        forged,
      );
      expect(sent, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(a.ecosystemById(ecosystemId), isNotNull);
      expect(a.ecosystemById(ecosystemId)!.contains(a.deviceId), isTrue);
    },
  );

  test('a relayed message keeps the original sender id', () async {
    final Directory dirC = await Directory.systemTemp.createTemp(
      'amethyst_sync_c',
    );
    final EcosystemController c = await start(dirC);
    try {
      await connect(a, c);
      await connect(b, c);
      final String bId = b.deviceId;
      final String cId = c.deviceId;

      final Ecosystem? created = await a.createEcosystem(
        name: 'Relay Table',
        deviceIds: [bId, cId],
      );
      final String ecosystemId = created!.id;
      await waitFor(() => b.incomingInvitations.isNotEmpty);
      await b.acceptInvitation(b.incomingInvitations.single.id);
      await waitFor(() => c.incomingInvitations.isNotEmpty);
      await c.acceptInvitation(c.incomingInvitations.single.id);
      await waitFor(
        () =>
            (a.ecosystemById(ecosystemId)?.contains(bId) ?? false) &&
            (a.ecosystemById(ecosystemId)?.contains(cId) ?? false),
      );
      await a.openTable(ecosystemId);

      // B sends to C only. C relays the valid message to A, and A must store
      // it with B as the author, not with the relaying peer C.
      final int sentAt = DateTime.now().millisecondsSinceEpoch;
      final String originSig = await b.identity!.crypto.sign(
        Wire.canonicalMessage(
          messageId: 'msg_relayed_1',
          ecosystemId: ecosystemId,
          senderId: bId,
          seq: 1,
          sentAt: sentAt,
          kind: 'text',
          body: 'relayed through a peer',
        ),
      );
      final bool sent = await meshes[bId]!.send(cId, 'msg', {
        'messageId': 'msg_relayed_1',
        'ecosystemId': ecosystemId,
        'senderId': bId,
        'senderName': b.deviceName,
        'kind': 'text',
        'body': 'relayed through a peer',
        'sentAt': sentAt,
        'seq': 1,
        'protocolVersion': 1,
        'originSig': originSig,
        'senderKey': b.identity!.publicKeyBase64,
      });
      expect(sent, isTrue);
      await waitFor(
        () => a
            .messagesFor(ecosystemId)
            .any((ChatMessage m) => m.id == 'msg_relayed_1'),
        reason: 'relayed message to arrive',
      );
      final ChatMessage message = a
          .messagesFor(ecosystemId)
          .singleWhere((ChatMessage m) => m.id == 'msg_relayed_1');
      expect(message.senderId, bId);
      expect(message.mine, isFalse);
      expect(message.body, 'relayed through a peer');
    } finally {
      controllers.remove(c);
      c.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await dirC.delete(recursive: true);
    }
  });

  test('the last opened ecosystem is restored after restart', () async {
    final Ecosystem? created = await a.createEcosystem(
      name: 'Restore Lab',
      deviceIds: const [],
    );
    final String ecosystemId = created!.id;
    a.markEcosystemOpened(ecosystemId);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final EcosystemController restarted = EcosystemController(
      storageDirectory: dirA,
      secretStore: stores[dirA.path],
      enableMesh: false,
    );
    controllers.add(restarted);
    await restarted.initialize();
    expect(restarted.lastEcosystemId, ecosystemId);
    expect(restarted.ecosystemById(ecosystemId), isNotNull);
  });
}
