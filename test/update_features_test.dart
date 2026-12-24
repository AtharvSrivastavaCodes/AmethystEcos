import 'dart:io';

import 'package:amethystecos/data/files/download_location_service.dart';
import 'package:amethystecos/data/files/file_open_service.dart';
import 'package:amethystecos/data/models/chat_message.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/store/app_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('amethyst_update_test');
  });

  tearDown(() async {
    try {
      if (await temp.exists()) await temp.delete(recursive: true);
    } on FileSystemException {
      // Windows may still hold the SQLite handle briefly.
    }
  });

  test('message receipt state round-trips through the model', () {
    final ChatMessage message = ChatMessage(
      id: 'msg_1',
      ecosystemId: 'eco_test1234',
      senderId: 'device_a',
      senderName: 'A',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
      body: 'hello',
      status: MessageStatus.seenAll,
      mine: true,
      seq: 1,
      recipients: const ['device_b', 'device_c'],
      deliveredTo: const {'device_b', 'device_c'},
      readBy: const {'device_b', 'device_c'},
    );
    final ChatMessage restored = ChatMessage.fromJson(
      message.toJson(),
      mineDeviceId: 'device_a',
    );
    expect(restored.status, MessageStatus.seenAll);
    expect(restored.recipients, ['device_b', 'device_c']);
    expect(restored.deliveredTo, {'device_b', 'device_c'});
    expect(restored.readBy, {'device_b', 'device_c'});
    expect(restored.mine, isTrue);
  });

  test('SQLite schema v2 persists receipts and resends read state', () async {
    final AppRepository repository = await openAppRepository(directory: temp);
    try {
      await repository.saveState(
        ecosystems: [
          Ecosystem(
            id: 'eco_test1234',
            name: 'Test',
            createdBy: 'device_a',
            createdAt: DateTime.fromMillisecondsSinceEpoch(1),
            revision: 1,
            members: const [],
          ),
        ],
        invitations: const [],
        settings: const {},
      );
      final ChatMessage incoming = ChatMessage(
        id: 'msg_in',
        ecosystemId: 'eco_test1234',
        senderId: 'device_a',
        senderName: 'A',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
        body: 'hi',
        status: MessageStatus.sent,
        seq: 1,
        readBy: const {'device_b'},
      );
      await repository.appendMessage(incoming);
      final List<LocalReadReceipt> receipts = await repository
          .loadLocalReadReceipts('eco_test1234', 'device_b');
      expect(receipts.single.messageId, 'msg_in');
      expect(receipts.single.senderId, 'device_a');

      final ChatMessage outgoing = ChatMessage(
        id: 'msg_out',
        ecosystemId: 'eco_test1234',
        senderId: 'device_b',
        senderName: 'B',
        createdAt: DateTime.fromMillisecondsSinceEpoch(2000),
        body: 'hello',
        mine: true,
        seq: 1,
        recipients: const ['device_a', 'device_c'],
      );
      await repository.appendMessage(outgoing);
      await repository.updateMessageState(
        'eco_test1234',
        'msg_out',
        status: MessageStatus.seen,
        deliveredTo: const ['device_a', 'device_c'],
        readBy: const ['device_a'],
      );
      final List<ChatMessage> loaded = await repository.loadLatest(
        'eco_test1234',
        mineDeviceId: 'device_b',
      );
      final ChatMessage restored = loaded.firstWhere((m) => m.id == 'msg_out');
      expect(restored.status, MessageStatus.seen);
      expect(restored.deliveredTo, {'device_a', 'device_c'});
      expect(restored.readBy, {'device_a'});
      expect(restored.recipients, ['device_a', 'device_c']);
    } finally {
      await repository.close();
    }
  });

  test(
    'downloads never overwrite existing files and keep extensions',
    () async {
      final Directory downloads = Directory('${temp.path}/Downloads');
      final File first = await DownloadLocationService.writeUniqueFile(
        directory: downloads,
        fileName: 'report.pdf',
        source: Stream<List<int>>.value([1, 2, 3]),
      );
      final File second = await DownloadLocationService.writeUniqueFile(
        directory: downloads,
        fileName: 'report.pdf',
        source: Stream<List<int>>.value([4, 5]),
      );
      expect(first.path, endsWith('report.pdf'));
      expect(second.path, endsWith('report (1).pdf'));
      expect(await first.readAsBytes(), [1, 2, 3]);
      expect(await second.readAsBytes(), [4, 5]);
      expect(
        downloads.listSync().whereType<File>().where(
          (f) => f.path.endsWith('.part'),
        ),
        isEmpty,
      );
    },
  );

  test('dangerous file types require confirmation', () {
    expect(FileOpenService.isDangerous('setup.exe'), isTrue);
    expect(FileOpenService.isDangerous('installer.APK'), isTrue);
    expect(FileOpenService.isDangerous('script.sh'), isTrue);
    expect(FileOpenService.isDangerous('notes.pdf'), isFalse);
    expect(FileOpenService.isDangerous('photo.png'), isFalse);
  });
}
