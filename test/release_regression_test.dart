import 'dart:io';

import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/models/chat_message.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/models/invitation.dart';
import 'package:amethystecos/data/net/lan_mesh.dart';
import 'package:amethystecos/data/notifications/notification_engine.dart';
import 'package:amethystecos/data/notifications/notification_service.dart';
import 'package:amethystecos/data/store/app_repository.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> waitFor(
  bool Function() predicate, {
  String? reason,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

Future<void> deleteDir(Directory directory) async {
  for (int i = 0; i < 40; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      // SQLite may still be closing on Windows.
    }
  }
}

class TestCluster {
  final List<Directory> dirs = [];
  final Map<String, MemorySecretStore> stores = {};
  final Map<String, LanMesh> meshes = {};
  final List<EcosystemController> controllers = [];

  Future<Directory> tempDir(String name) async {
    final Directory dir = await Directory.systemTemp.createTemp(
      'amethyst_reg_$name',
    );
    dirs.add(dir);
    return dir;
  }

  Future<EcosystemController> start(
    Directory dir, {
    Duration heartbeatInterval = const Duration(seconds: 5),
    Duration idleTimeout = const Duration(seconds: 25),
  }) async {
    final MemorySecretStore store = stores.putIfAbsent(
      dir.path,
      MemorySecretStore.new,
    );
    final EcosystemController controller = EcosystemController(
      storageDirectory: dir,
      secretStore: store,
      meshBuilder: (identity) {
        final LanMesh mesh = LanMesh(
          identity: identity,
          discoveryEnabled: false,
          heartbeatInterval: heartbeatInterval,
          idleTimeout: idleTimeout,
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
    final EcosystemController dialer = x.deviceId.compareTo(y.deviceId) < 0
        ? x
        : y;
    final EcosystemController listener = identical(dialer, x) ? y : x;
    final int? port = meshes[listener.deviceId]?.port;
    expect(port, isNotNull);
    await meshes[dialer.deviceId]!.connectToEndpoint('127.0.0.1', port!);
    await waitFor(
      () => x.isConnected(y.deviceId) && y.isConnected(x.deviceId),
      reason: 'authenticated loopback connection',
    );
  }

  Future<void> stop(EcosystemController controller) async {
    final String id = controller.deviceId;
    controllers.remove(controller);
    controller.dispose();
    meshes.remove(id);
    await waitFor(() => !meshes.containsKey(id) || true);
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }

  Future<void> cleanup() async {
    for (final EcosystemController controller in List.of(controllers)) {
      controller.dispose();
    }
    controllers.clear();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    for (final Directory dir in dirs) {
      await deleteDir(dir);
    }
  }
}

Future<String> createAndJoin(
  EcosystemController creator,
  List<EcosystemController> members, {
  String name = 'Regression Table',
}) async {
  final Ecosystem? created = await creator.createEcosystem(
    name: name,
    deviceIds: [for (final EcosystemController m in members) m.deviceId],
  );
  expect(created, isNotNull);
  final String ecosystemId = created!.id;
  for (final EcosystemController member in members) {
    await waitFor(
      () => member.incomingInvitations.any(
        (Invitation i) => i.ecosystemId == ecosystemId,
      ),
      reason: 'invitation to ${member.deviceName}',
    );
    final Invitation invite = member.incomingInvitations.firstWhere(
      (Invitation i) => i.ecosystemId == ecosystemId,
    );
    await member.acceptInvitation(invite.id);
  }
  for (final EcosystemController member in members) {
    await waitFor(
      () =>
          creator.ecosystemById(ecosystemId)?.contains(member.deviceId) ??
          false,
      reason: 'membership update to reach the creator',
    );
  }
  return ecosystemId;
}

void main() {
  group('read receipts and lifecycle', () {
    late TestCluster cluster;
    late EcosystemController a;
    late EcosystemController b;

    setUp(() async {
      cluster = TestCluster();
      a = await cluster.start(await cluster.tempDir('a'));
      b = await cluster.start(await cluster.tempDir('b'));
      await cluster.connect(a, b);
    });

    tearDown(() async {
      await cluster.cleanup();
    });

    test('a two-device read returns two blue ticks (seenAll)', () async {
      final String ecosystemId = await createAndJoin(a, [b]);
      await a.openTable(ecosystemId);
      await b.openTable(ecosystemId);
      b.setTableVisible(ecosystemId, true);

      await a.sendMessage(ecosystemId, 'Hello two devices');
      await waitFor(
        () =>
            a.messagesFor(ecosystemId).isNotEmpty &&
            a.messagesFor(ecosystemId).single.status == MessageStatus.seenAll,
        reason: 'two blue ticks after the only recipient reads',
      );
    });

    test(
      'three-device partial read is seen, complete read is seenAll',
      () async {
        final EcosystemController c = await cluster.start(
          await cluster.tempDir('c'),
        );
        await cluster.connect(a, c);
        final String ecosystemId = await createAndJoin(a, [b, c]);
        await a.openTable(ecosystemId);
        await b.openTable(ecosystemId);
        await c.openTable(ecosystemId);

        await a.sendMessage(ecosystemId, 'Group message');
        await waitFor(() => b.messagesFor(ecosystemId).isNotEmpty);
        await waitFor(() => c.messagesFor(ecosystemId).isNotEmpty);

        b.setTableVisible(ecosystemId, true);
        await waitFor(
          () =>
              a.messagesFor(ecosystemId).isNotEmpty &&
              a.messagesFor(ecosystemId).single.status == MessageStatus.seen,
          reason: 'one blue tick for a partial read',
        );

        c.setTableVisible(ecosystemId, true);
        await waitFor(
          () =>
              a.messagesFor(ecosystemId).single.status == MessageStatus.seenAll,
          reason: 'two blue ticks after every recipient reads',
        );
      },
    );

    test('receipts persist when the sender table is not loaded', () async {
      final String ecosystemId = await createAndJoin(a, [b]);
      final Directory dirA = a.storageDirectory!;
      await a.openTable(ecosystemId);
      await a.sendMessage(ecosystemId, 'Persisted before restart');
      await b.openTable(ecosystemId);
      await waitFor(
        () => b.messagesFor(ecosystemId).isNotEmpty,
        reason: 'message to reach B',
      );
      // A restarts without loading its table.
      await cluster.stop(a);
      final EcosystemController restarted = await cluster.start(dirA);
      await cluster.connect(restarted, b);
      b.setTableVisible(ecosystemId, true);
      await waitFor(
        () =>
            b.messagesFor(ecosystemId).isNotEmpty &&
            b.messagesFor(ecosystemId).single.readBy.contains(b.deviceId),
        reason: 'receiver marked the message read',
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await restarted.openTable(ecosystemId);
      final List<ChatMessage> messages = restarted.messagesFor(ecosystemId);
      expect(messages, isNotEmpty);
      expect(messages.single.status, MessageStatus.seenAll);
    });

    test('losing focus does not mark messages read; resume does', () async {
      await b.setNotificationsEnabled(true);
      final String ecosystemId = await createAndJoin(a, [b]);
      await a.openTable(ecosystemId);
      await b.openTable(ecosystemId);
      b.setTableVisible(ecosystemId, true);
      b.dismissBannerNotification();

      // Another window has focus (inactive): the app is not focused.
      await b.setActive(false);
      await a.sendMessage(ecosystemId, 'While unfocused');
      await waitFor(
        () => b.bannerNotification?.title == 'New message in Regression Table',
        reason: 'notification while another window is focused',
      );
      expect(b.unreadFor(ecosystemId), 1);
      await waitFor(
        () =>
            a.messagesFor(ecosystemId).isNotEmpty &&
            a.messagesFor(ecosystemId).single.status == MessageStatus.delivered,
        reason: 'delivered but not read while unfocused',
      );
      expect(
        a.messagesFor(ecosystemId).single.status,
        isNot(MessageStatus.seenAll),
      );

      // Returning to the open table marks it read and sends the receipt.
      await b.setActive(true);
      await waitFor(
        () => a.messagesFor(ecosystemId).single.status == MessageStatus.seenAll,
        reason: 'read receipt after resume',
      );
      expect(b.unreadFor(ecosystemId), 0);
    });

    test('unread count survives an application restart', () async {
      final String ecosystemId = await createAndJoin(a, [b]);
      await b.openTable(ecosystemId);
      b.setTableVisible(ecosystemId, true);
      await b.setActive(false);
      await a.sendMessage(ecosystemId, 'Unread after restart');
      await waitFor(() => b.unreadFor(ecosystemId) == 1);

      final Directory dirB = b.storageDirectory!;
      await cluster.stop(b);
      final EcosystemController restarted = EcosystemController(
        storageDirectory: dirB,
        secretStore: cluster.stores[dirB.path],
        enableMesh: false,
      );
      cluster.controllers.add(restarted);
      await restarted.initialize();
      expect(restarted.unreadFor(ecosystemId), 1);
    });

    test('removed members do not block pending receipts', () async {
      final EcosystemController c = await cluster.start(
        await cluster.tempDir('c'),
      );
      await cluster.connect(a, c);
      final String ecosystemId = await createAndJoin(a, [b, c]);
      await a.openTable(ecosystemId);
      await b.openTable(ecosystemId);
      await c.openTable(ecosystemId);
      await a.sendMessage(ecosystemId, 'Sent before removal');
      await waitFor(
        () => b.messagesFor(ecosystemId).isNotEmpty,
        reason: 'message to reach B',
      );
      await waitFor(
        () => c.messagesFor(ecosystemId).isNotEmpty,
        reason: 'message to reach C',
      );

      await a.removeMember(ecosystemId, c.deviceId);
      b.setTableVisible(ecosystemId, true);
      await waitFor(
        () =>
            a.messagesFor(ecosystemId).isNotEmpty &&
            a.messagesFor(ecosystemId).single.status == MessageStatus.seenAll,
        reason: 'removed recipient no longer blocks seenAll',
      );
      final ChatMessage message = a.messagesFor(ecosystemId).single;
      expect(message.recipients, contains(c.deviceId));
      expect(message.recipients, contains(b.deviceId));
    });

    test('non-creator rename cannot inflate the membership revision', () async {
      final EcosystemController c = await cluster.start(
        await cluster.tempDir('c'),
      );
      await cluster.connect(a, c);
      final String ecosystemId = await createAndJoin(a, [b, c]);
      final int before = a.ecosystemById(ecosystemId)!.revision;

      final Ecosystem current = b.ecosystemById(ecosystemId)!;
      final Map<String, Object?> forged = current.toJson();
      forged['revision'] = 999999;
      forged['members'] = [
        for (final EcosystemMember member in current.members)
          member.deviceId == b.deviceId
              ? member.copyWith(name: 'Inflated Name').toJson()
              : member.toJson(),
      ];
      expect(
        await cluster.meshes[b.deviceId]!.send(
          a.deviceId,
          'membership',
          forged,
        ),
        isTrue,
      );
      await waitFor(
        () =>
            a.ecosystemById(ecosystemId)?.member(b.deviceId)?.name ==
            'Inflated Name',
        reason: 'legitimate own-name change is merged',
      );
      expect(a.ecosystemById(ecosystemId)!.revision, before);

      await a.removeMember(ecosystemId, c.deviceId);
      expect(a.ecosystemById(ecosystemId)!.revision, before + 1);
      expect(a.ecosystemById(ecosystemId)!.contains(c.deviceId), isFalse);
    });
  });

  group('relayed message security and receipts', () {
    late TestCluster cluster;

    setUp(() => cluster = TestCluster());
    tearDown(() => cluster.cleanup());

    test(
      'relayed messages need the author signature; receipts relay back',
      () async {
        final Directory dirA = await cluster.tempDir('relay_a');
        final Directory dirB = await cluster.tempDir('relay_b');
        final Directory dirC = await cluster.tempDir('relay_c');
        final EcosystemController a = await cluster.start(dirA);
        final EcosystemController b = await cluster.start(dirB);
        final EcosystemController c = await cluster.start(dirC);
        await cluster.connect(a, b);
        await cluster.connect(a, c);
        await cluster.connect(b, c);

        final String ecosystemId = await createAndJoin(a, [b, c]);
        // Restart A and connect it only to C. B and C stay connected, so A
        // and B must communicate through C.
        await cluster.stop(a);
        final EcosystemController a2 = await cluster.start(dirA);
        await cluster.connect(a2, c);
        await waitFor(
          () => !a2.isConnected(b.deviceId) && a2.isConnected(c.deviceId),
        );

        // C tries to forge a message as B without B's signature.
        final int now = DateTime.now().millisecondsSinceEpoch;
        expect(
          await cluster.meshes[c.deviceId]!.send(a2.deviceId, 'msg', {
            'messageId': 'msg_forged_1',
            'ecosystemId': ecosystemId,
            'senderId': b.deviceId,
            'senderName': b.deviceName,
            'kind': 'text',
            'body': 'forged',
            'sentAt': now,
            'seq': 1,
            'protocolVersion': 1,
            'originSig': 'AAAA',
            'senderKey': b.identity!.publicKeyBase64,
          }),
          isTrue,
        );
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(
          a2
              .messagesFor(ecosystemId)
              .any((ChatMessage m) => m.id == 'msg_forged_1'),
          isFalse,
        );

        // A huge sequence jump from a direct peer is rejected.
        expect(
          await cluster.meshes[c.deviceId]!.send(a2.deviceId, 'msg', {
            'messageId': 'msg_seq_jump',
            'ecosystemId': ecosystemId,
            'senderId': c.deviceId,
            'senderName': c.deviceName,
            'kind': 'text',
            'body': 'poison',
            'sentAt': now,
            'seq': 999999,
            'protocolVersion': 1,
          }),
          isTrue,
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(
          a2
              .messagesFor(ecosystemId)
              .any((ChatMessage m) => m.id == 'msg_seq_jump'),
          isFalse,
        );

        // A real message from A reaches B through C, and B's read receipt
        // returns to A through C.
        await a2.openTable(ecosystemId);
        await b.openTable(ecosystemId);
        await a2.sendMessage(ecosystemId, 'Relayed hello');
        await waitFor(
          () => b
              .messagesFor(ecosystemId)
              .any((ChatMessage m) => m.body == 'Relayed hello'),
          reason: 'message relayed from A to B through C',
        );
        final String messageId = b
            .messagesFor(ecosystemId)
            .firstWhere((ChatMessage m) => m.body == 'Relayed hello')
            .id;
        final ChatMessage atB = b
            .messagesFor(ecosystemId)
            .firstWhere((ChatMessage m) => m.id == messageId);
        expect(atB.senderId, a2.deviceId);

        b.setTableVisible(ecosystemId, true);
        await waitFor(
          () => a2
              .messagesFor(ecosystemId)
              .any(
                (ChatMessage m) =>
                    m.id == messageId && m.status == MessageStatus.seen,
              ),
          reason: 'read receipt relayed from B to A through C',
        );

        await c.openTable(ecosystemId);
        c.setTableVisible(ecosystemId, true);
        await waitFor(
          () => a2
              .messagesFor(ecosystemId)
              .any(
                (ChatMessage m) =>
                    m.id == messageId && m.status == MessageStatus.seenAll,
              ),
          reason: 'complete read state after both recipients read',
        );
      },
    );

    test('authenticated ping keeps a quiet session alive', () async {
      final EcosystemController x = await cluster.start(
        await cluster.tempDir('hb_x'),
        heartbeatInterval: const Duration(milliseconds: 80),
        idleTimeout: const Duration(milliseconds: 600),
      );
      final EcosystemController y = await cluster.start(
        await cluster.tempDir('hb_y'),
        heartbeatInterval: const Duration(milliseconds: 80),
        idleTimeout: const Duration(milliseconds: 600),
      );
      await cluster.connect(x, y);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(x.isConnected(y.deviceId), isTrue);
      expect(y.isConnected(x.deviceId), isTrue);
    });
  });

  group('repository and notifications', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('amethyst_reg_repo');
    });

    tearDown(() async {
      await deleteDir(temp);
    });

    test('ecosystem removal is atomic and leaves other data intact', () async {
      final AppRepository repository = await openAppRepository(directory: temp);
      try {
        final Ecosystem keep = Ecosystem(
          id: 'eco_keep1234',
          name: 'Keep',
          createdBy: 'device_a',
          createdAt: DateTime.fromMillisecondsSinceEpoch(1),
          revision: 1,
          members: const [],
        );
        final Ecosystem drop = Ecosystem(
          id: 'eco_drop1234',
          name: 'Drop',
          createdBy: 'device_a',
          createdAt: DateTime.fromMillisecondsSinceEpoch(2),
          revision: 1,
          members: const [],
        );
        await repository.saveState(
          ecosystems: [keep, drop],
          invitations: [
            Invitation(
              id: 'inv_1',
              ecosystemId: drop.id,
              ecosystemName: drop.name,
              fromDeviceId: 'device_a',
              fromDeviceName: 'A',
              toDeviceId: 'device_b',
              createdAt: DateTime.fromMillisecondsSinceEpoch(3),
              expiresAt: DateTime.fromMillisecondsSinceEpoch(999999999),
              members: const [],
              revision: 1,
            ),
          ],
          settings: const {'onboarded': true},
        );
        await repository.appendMessage(
          ChatMessage(
            id: 'msg_drop',
            ecosystemId: drop.id,
            senderId: 'device_a',
            senderName: 'A',
            createdAt: DateTime.fromMillisecondsSinceEpoch(4),
            body: 'bye',
            seq: 1,
          ),
        );
        await repository.appendMessage(
          ChatMessage(
            id: 'msg_keep',
            ecosystemId: keep.id,
            senderId: 'device_a',
            senderName: 'A',
            createdAt: DateTime.fromMillisecondsSinceEpoch(5),
            body: 'stay',
            seq: 1,
          ),
        );

        await repository.removeEcosystemAtomically(drop.id);

        final PersistedState state = await repository.loadState();
        expect(state.ecosystems.map((Ecosystem e) => e.id), [keep.id]);
        expect(state.invitations, isEmpty);
        expect(await repository.containsMessage(drop.id, 'msg_drop'), isFalse);
        expect(await repository.containsMessage(keep.id, 'msg_keep'), isTrue);
        expect(await repository.unreadCount(keep.id, 'device_b'), 1);
      } finally {
        await repository.close();
      }
    });

    test(
      'older unread messages beyond the newest page are still reported',
      () async {
        final AppRepository repository = await openAppRepository(
          directory: temp,
        );
        try {
          final Ecosystem eco = Ecosystem(
            id: 'eco_page1234',
            name: 'Pages',
            createdBy: 'device_a',
            createdAt: DateTime.fromMillisecondsSinceEpoch(1),
            revision: 1,
            members: const [],
          );
          await repository.saveState(
            ecosystems: [eco],
            invitations: const [],
            settings: const {},
          );
          for (int i = 1; i <= 70; i++) {
            await repository.appendMessage(
              ChatMessage(
                id: 'msg_$i',
                ecosystemId: eco.id,
                senderId: 'device_b',
                senderName: 'B',
                createdAt: DateTime.fromMillisecondsSinceEpoch(1000 + i),
                body: 'm$i',
                seq: i,
              ),
            );
          }
          final List<ChatMessage> latest = await repository.loadLatest(
            eco.id,
            mineDeviceId: 'device_a',
          );
          expect(latest.length, 60);
          final List<ChatMessage> unread = await repository.loadUnreadIncoming(
            eco.id,
            'device_a',
          );
          expect(unread.length, 70);
          expect(await repository.unreadCount(eco.id, 'device_a'), 70);
        } finally {
          await repository.close();
        }
      },
    );

    test('a stalled transport does not block later notifications', () async {
      final List<String> delivered = [];
      final NotificationEngine engine = NotificationEngine(
        transport: (AppNotification notification) {
          if (notification.key == 'slow') {
            return Future<bool>.delayed(
              const Duration(seconds: 10),
              () => true,
            );
          }
          delivered.add(notification.key);
          return Future<bool>.value(true);
        },
        maxAttempts: 1,
        deliveryTimeout: const Duration(milliseconds: 60),
      );
      engine.enabled = true;
      engine.permission = NotificationPermission.granted;
      engine.emit(
        AppNotification(
          key: 'slow',
          title: 'Slow',
          body: 'Stuck',
          target: NotificationTarget.table,
        ),
      );
      engine.emit(
        AppNotification(
          key: 'fast',
          title: 'Fast',
          body: 'Ready',
          target: NotificationTarget.table,
        ),
      );
      await waitFor(
        () => delivered.contains('fast'),
        reason: 'second notification delivered independently',
        timeout: const Duration(seconds: 2),
      );
      engine.dispose();
    });
  });
}
