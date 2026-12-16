import 'dart:convert';
import 'dart:io';

import 'package:amethystecos/core/platform/app_platform.dart';
import 'package:amethystecos/data/models/chat_message.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/models/ecosystem_device.dart';
import 'package:amethystecos/data/store/app_repository.dart';
import 'package:flutter_test/flutter_test.dart';

Ecosystem _ecosystem(String id, String name, DateTime createdAt) {
  return Ecosystem(
    id: id,
    name: name,
    createdAt: createdAt,
    createdBy: 'device-self',
    revision: 1,
    members: [
      EcosystemMember(
        deviceId: 'device-self',
        name: 'Self',
        platform: AppPlatform.linux,
        joinedAt: createdAt,
      ),
    ],
  );
}

ChatMessage _message({
  required String id,
  required String ecosystemId,
  required String senderId,
  required int seq,
  required DateTime createdAt,
  String? body,
}) {
  return ChatMessage(
    id: id,
    ecosystemId: ecosystemId,
    senderId: senderId,
    senderName: 'Sender $senderId',
    createdAt: createdAt,
    body: body ?? id,
    status: MessageStatus.sent,
    seq: seq,
    protocolVersion: 1,
  );
}

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('amethyst_repo');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test(
    'state and messages survive closing and reopening the database',
    () async {
      final DateTime now = DateTime.now();
      final AppRepository repository = await openAppRepository(
        directory: directory,
      );
      await repository.saveState(
        ecosystems: [_ecosystem('eco_a', 'Workspace', now)],
        invitations: const [],
        settings: {'motion': true, 'autoScan': false},
      );
      await repository.appendMessage(
        _message(
          id: 'm1',
          ecosystemId: 'eco_a',
          senderId: 'device-self',
          seq: 1,
          createdAt: now,
        ),
      );
      await repository.close();

      final AppRepository reopened = await openAppRepository(
        directory: directory,
      );
      final PersistedState state = await reopened.loadState();
      expect(state.ecosystems.single.name, 'Workspace');
      expect(state.ecosystems.single.members.single.deviceId, 'device-self');
      expect(state.settings['motion'], isTrue);
      expect(state.settings['autoScan'], isFalse);

      final List<ChatMessage> messages = await reopened.loadLatest(
        'eco_a',
        mineDeviceId: 'device-self',
      );
      expect(messages.single.id, 'm1');
      expect(messages.single.mine, isTrue);
      expect(messages.single.seq, 1);
      await reopened.close();
    },
  );

  test('messages are deduplicated and keep chronological order', () async {
    final DateTime base = DateTime.utc(2026, 1, 1, 12, 0);
    final AppRepository repository = await openAppRepository(
      directory: directory,
    );
    await repository.saveState(
      ecosystems: [_ecosystem('eco_a', 'Workspace', base)],
      invitations: const [],
      settings: const {},
    );
    final ChatMessage later = _message(
      id: 'm2',
      ecosystemId: 'eco_a',
      senderId: 'device-b',
      seq: 2,
      createdAt: base.add(const Duration(seconds: 20)),
    );
    final ChatMessage earlier = _message(
      id: 'm1',
      ecosystemId: 'eco_a',
      senderId: 'device-b',
      seq: 1,
      createdAt: base.add(const Duration(seconds: 10)),
    );
    await repository.appendMessage(later);
    await repository.appendMessage(earlier);
    await repository.appendMessage(later);

    final List<ChatMessage> messages = await repository.loadLatest(
      'eco_a',
      mineDeviceId: 'device-self',
    );
    expect(messages.map((ChatMessage m) => m.id), ['m1', 'm2']);
    expect(await repository.containsMessage('eco_a', 'm1'), isTrue);
    expect(await repository.containsMessage('eco_a', 'missing'), isFalse);
    await repository.close();
  });

  test('pagination loads older pages in order', () async {
    final DateTime base = DateTime.utc(2026, 1, 1, 12, 0);
    final AppRepository repository = await openAppRepository(
      directory: directory,
    );
    await repository.saveState(
      ecosystems: [_ecosystem('eco_a', 'Workspace', base)],
      invitations: const [],
      settings: const {},
    );
    for (int i = 0; i < 5; i++) {
      await repository.appendMessage(
        _message(
          id: 'm$i',
          ecosystemId: 'eco_a',
          senderId: 'device-b',
          seq: i + 1,
          createdAt: base.add(Duration(seconds: i)),
        ),
      );
    }
    final List<ChatMessage> latest = await repository.loadLatest(
      'eco_a',
      mineDeviceId: 'device-self',
      limit: 2,
    );
    expect(latest.map((ChatMessage m) => m.id), ['m3', 'm4']);
    final List<ChatMessage> older = await repository.loadOlder(
      'eco_a',
      mineDeviceId: 'device-self',
      oldestId: latest.first.id,
      limit: 2,
    );
    expect(older.map((ChatMessage m) => m.id), ['m1', 'm2']);
    await repository.close();
  });

  test('sequence metadata supports sync and cursor storage', () async {
    final DateTime base = DateTime.utc(2026, 1, 1, 12, 0);
    final AppRepository repository = await openAppRepository(
      directory: directory,
    );
    await repository.saveState(
      ecosystems: [
        _ecosystem('eco_a', 'A', base),
        _ecosystem('eco_b', 'B', base),
      ],
      invitations: const [],
      settings: const {},
    );
    await repository.appendMessage(
      _message(
        id: 'a1',
        ecosystemId: 'eco_a',
        senderId: 'device-b',
        seq: 1,
        createdAt: base,
      ),
    );
    await repository.appendMessage(
      _message(
        id: 'a3',
        ecosystemId: 'eco_a',
        senderId: 'device-b',
        seq: 3,
        createdAt: base.add(const Duration(seconds: 2)),
      ),
    );
    await repository.appendMessage(
      _message(
        id: 'b1',
        ecosystemId: 'eco_b',
        senderId: 'device-b',
        seq: 1,
        createdAt: base,
      ),
    );

    expect((await repository.maxSequences('eco_a'))['device-b'], 3);
    final List<ChatMessage> missing = await repository.messagesAfter(
      'eco_a',
      'device-b',
      1,
      mineDeviceId: 'device-self',
    );
    expect(missing.map((ChatMessage m) => m.id), ['a3']);
    expect((await repository.loadSyncCursors('eco_a'))['device-b'], 3);
    expect((await repository.maxSequences('eco_b'))['device-b'], 1);

    // Removing an ecosystem removes only that ecosystem's messages.
    await repository.saveState(
      ecosystems: [_ecosystem('eco_b', 'B', base)],
      invitations: const [],
      settings: const {},
    );
    expect(await repository.containsMessage('eco_a', 'a1'), isFalse);
    expect(await repository.containsMessage('eco_b', 'b1'), isTrue);
    await repository.close();
  });

  test(
    'legacy JSON and JSONL data is imported once without deleting files',
    () async {
      final DateTime base = DateTime.utc(2026, 1, 1, 12, 0);
      final Ecosystem ecosystem = _ecosystem('eco_legacy', 'Legacy', base);
      await File('${directory.path}/state.json').writeAsString(
        jsonEncode({
          'version': 1,
          'ecosystems': [ecosystem.toJson()],
          'invitations': [],
          'settings': {'motion': false},
        }),
      );
      final Directory messagesDir = Directory('${directory.path}/messages');
      await messagesDir.create();
      final File log = File('${messagesDir.path}/eco_legacy.jsonl');
      await log.writeAsString(
        [
          jsonEncode(
            ChatMessage(
              id: 'old1',
              ecosystemId: 'eco_legacy',
              senderId: 'device-old',
              senderName: 'Old',
              createdAt: base,
              body: 'first',
            ).toJson(),
          ),
          jsonEncode(
            ChatMessage(
              id: 'old2',
              ecosystemId: 'eco_legacy',
              senderId: 'device-old',
              senderName: 'Old',
              createdAt: base.add(const Duration(seconds: 1)),
              body: 'second',
            ).toJson(),
          ),
        ].join('\n'),
      );

      final AppRepository repository = await openAppRepository(
        directory: directory,
      );
      final PersistedState state = await repository.loadState();
      expect(state.ecosystems.single.id, 'eco_legacy');
      expect(state.settings['motion'], isFalse);

      final List<ChatMessage> messages = await repository.loadLatest(
        'eco_legacy',
        mineDeviceId: 'device-self',
      );
      expect(messages.map((ChatMessage m) => m.body), ['first', 'second']);
      expect(messages.map((ChatMessage m) => m.seq), [1, 2]);
      expect(await File('${directory.path}/state.json').exists(), isTrue);
      expect(await log.exists(), isTrue);
      await repository.close();

      // Reopening must not import the legacy log a second time.
      final AppRepository reopened = await openAppRepository(
        directory: directory,
      );
      expect(
        (await reopened.loadLatest(
          'eco_legacy',
          mineDeviceId: 'device-self',
        )).length,
        2,
      );
      await reopened.close();
    },
  );

  test('known devices persist across restarts', () async {
    final AppRepository repository = await openAppRepository(
      directory: directory,
    );
    await repository.upsertKnownDevice(
      EcosystemDevice(
        id: 'device-b',
        name: 'Nave\'s Phone',
        platform: AppPlatform.android,
        osVersion: 'Android 16',
        lastSeen: DateTime.fromMillisecondsSinceEpoch(1000000),
        ipAddress: '192.168.1.20',
        port: 45123,
      ),
    );
    final List<EcosystemDevice> devices = await repository.loadKnownDevices();
    expect(devices.single.id, 'device-b');
    expect(devices.single.platform, AppPlatform.android);
    await repository.close();
  });
}
