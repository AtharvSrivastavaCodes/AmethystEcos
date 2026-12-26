import 'dart:io';

import 'package:amethystecos/data/files/file_transfer_service.dart';
import 'package:amethystecos/data/files/incoming_share.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/models/chat_message.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/models/file_attachment.dart';
import 'package:amethystecos/data/net/lan_mesh.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:amethystecos/state/file_transfer_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> waitFor(
  bool Function() predicate, {
  String? reason,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

Uint8List testBytes(int length) {
  final Uint8List bytes = Uint8List(length);
  for (int i = 0; i < length; i++) {
    bytes[i] = (i * 31 + 17) & 0xff;
  }
  return bytes;
}

Future<void> deleteDirectory(Directory directory) async {
  for (int attempt = 0; attempt < 40; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      // SQLite may still be closing on Windows; try again.
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FileAttachment', () {
    test('round-trips metadata and validates unsafe input', () {
      const FileAttachment attachment = FileAttachment(
        fileId: 'file_abcdefgh1234',
        name: 'Report final.pdf',
        size: 2048,
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        mimeType: 'application/pdf',
        ownerDeviceId: 'device_a',
      );
      expect(attachment.isValid, isTrue);
      expect(attachment.category, FileCategory.document);
      expect(attachment.extension, 'pdf');
      final FileAttachment parsed = FileAttachment.tryParse(
        attachment.toJson(),
      )!;
      expect(parsed.fileId, attachment.fileId);
      expect(parsed.name, attachment.name);
      expect(parsed.sha256, attachment.sha256);

      expect(
        FileAttachment.tryParse({
          ...attachment.toJson(),
          'fileId': '../secret',
        }),
        isNull,
      );
      expect(
        FileAttachment.tryParse({...attachment.toJson(), 'name': '../evil.sh'}),
        isNull,
      );
      expect(
        FileAttachment.tryParse({...attachment.toJson(), 'sha256': 'nothex'}),
        isNull,
      );
      expect(
        FileAttachment.tryParse({...attachment.toJson(), 'size': -1}),
        isNull,
      );
    });

    test('chat messages keep text messages and regain file metadata', () {
      final ChatMessage text = ChatMessage.fromJson({
        'id': 'msg_1',
        'ecosystemId': 'eco_abcdefgh',
        'senderId': 'device_a',
        'senderName': 'Alice',
        'createdAt': 1000,
        'kind': 'text',
        'body': 'hello',
        'status': 'sent',
        'seq': 1,
      });
      expect(text.kind, MessageKind.text);
      expect(text.attachment, isNull);
      expect(text.body, 'hello');

      const FileAttachment attachment = FileAttachment(
        fileId: 'file_abcdefgh1234',
        name: 'notes.txt',
        size: 5,
        sha256:
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );
      final ChatMessage file = ChatMessage.fromJson({
        'id': 'msg_2',
        'ecosystemId': 'eco_abcdefgh',
        'senderId': 'device_a',
        'senderName': 'Alice',
        'createdAt': 1000,
        'kind': 'file',
        'body': 'notes.txt',
        'attachment': attachment.toJson(),
        'status': 'sent',
        'seq': 2,
      });
      expect(file.kind, MessageKind.file);
      expect(file.attachment?.sha256, attachment.sha256);
      expect(file.isFile, isTrue);
    });
  });

  group('FileTransferService', () {
    late Directory temp;
    late FileTransferService service;
    const String ecosystemId = 'eco_testecosystem';

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('amethyst_files');
      service = await FileTransferService.open(storageDirectory: temp);
    });

    tearDown(() async {
      await deleteDirectory(temp);
    });

    test('streams a file into shared storage and verifies it', () async {
      final Uint8List bytes = testBytes(150 * 1024);
      final File source = File('${temp.path}/source.bin');
      await source.writeAsBytes(bytes);

      final StoredFile stored = await service.importFile(
        ecosystemId: ecosystemId,
        source: source,
        displayName: 'archive data.bin',
      );
      expect(stored.size, bytes.length);
      expect(stored.sha256, hasLength(64));
      expect(service.hasSharedFile(ecosystemId, stored.fileId), isTrue);
      expect(await service.sha256File(stored.file), stored.sha256);
      expect(service.sharedFileIds(ecosystemId), [stored.fileId]);
      expect(service.sharedFileIds('eco_other1234'), isEmpty);
    });

    test(
      'rejects path traversal references and serves no arbitrary file',
      () async {
        expect(
          service.localSharedFile(ecosystemId, '../../identity.json'),
          isNull,
        );
        expect(service.localSharedFile('../evil', 'file_abcdefgh1234'), isNull);
        expect(service.localSharedFile(ecosystemId, 'not-a-file-id'), isNull);
        await expectLater(
          service.importFile(
            ecosystemId: '../escape',
            source: File('${temp.path}/missing.txt'),
          ),
          throwsA(isA<FileTransferException>()),
        );
      },
    );

    test('resumes a partial receive and checks the final hash', () async {
      final Uint8List bytes = testBytes(120 * 1024);
      final File source = File('${temp.path}/resume.bin');
      await source.writeAsBytes(bytes);
      final StoredFile stored = await service.importFile(
        ecosystemId: ecosystemId,
        source: source,
        displayName: 'resume.bin',
      );
      final FileAttachment attachment = stored.toAttachment('device_a');

      final ReceiveSession first = await service.beginReceive(
        ecosystemId: ecosystemId,
        attachment: attachment,
        offset: 0,
      );
      final Uint8List firstChunk = await service.readChunk(
        stored.file,
        0,
        FileLimits.chunkBytes,
      );
      await service.writeChunk(first, 0, firstChunk);
      await service.abortReceive(first);
      expect(
        service.partialLength(ecosystemId, attachment.fileId),
        firstChunk.length,
      );

      // Corrupt metadata must fail and remove the partial file.
      final FileAttachment bad = FileAttachment(
        fileId: attachment.fileId,
        name: attachment.name,
        size: attachment.size,
        sha256:
            'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      );
      final ReceiveSession corrupt = await service.beginReceive(
        ecosystemId: ecosystemId,
        attachment: bad,
        offset: 0,
      );
      await expectLater(
        service.finishReceive(corrupt, name: bad.name),
        throwsA(isA<FileTransferException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.partialLength(ecosystemId, attachment.fileId), 0);

      // A fresh receive succeeds and moves the file into shared storage.
      final ReceiveSession session = await service.beginReceive(
        ecosystemId: ecosystemId,
        attachment: attachment,
        offset: 0,
      );
      int offset = 0;
      while (offset < attachment.size) {
        final int length = attachment.size - offset < FileLimits.chunkBytes
            ? attachment.size - offset
            : FileLimits.chunkBytes;
        final Uint8List chunk = await service.readChunk(
          stored.file,
          offset,
          length,
        );
        await service.writeChunk(session, offset, chunk);
        offset += chunk.length;
      }
      final StoredFile finished = await service.finishReceive(
        session,
        name: attachment.name,
      );
      expect(finished.sha256, attachment.sha256);
      expect(await finished.file.readAsBytes(), bytes);
    });

    test('exports downloads without overwriting existing files', () async {
      final File source = File('${temp.path}/download-source.txt');
      await source.writeAsString('hello downloads');
      final File first = await service.exportDownload(
        ecosystemId: ecosystemId,
        fileName: 'notes.txt',
        source: source,
      );
      final File second = await service.exportDownload(
        ecosystemId: ecosystemId,
        fileName: 'notes.txt',
        source: source,
      );
      expect(await first.readAsString(), 'hello downloads');
      expect(second.path, isNot(first.path));
      expect(second.path, contains('notes (1).txt'));
    });
  });

  group('IncomingShareService', () {
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(IncomingShareService.channel, null);
    });

    test('parses valid entries and ignores malformed ones', () {
      final List<IncomingShareFile> files = IncomingShareService.parseList([
        {'path': '/tmp/a.jpg', 'name': 'a.jpg', 'mimeType': 'image/jpeg'},
        {'path': '', 'name': 'empty.jpg'},
        'not a map',
        {'path': '/tmp/b.txt', 'name': 'b.txt'},
      ]);
      expect(files, hasLength(2));
      expect(files.first.name, 'a.jpg');
      expect(files.last.mimeType, isNull);
    });

    test('consumePending reads the native share list', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(IncomingShareService.channel, (
            MethodCall call,
          ) async {
            if (call.method != 'consumeSharedFiles') return null;
            return [
              {'path': '/cache/a.pdf', 'name': 'a.pdf'},
            ];
          });
      final List<IncomingShareFile> files =
          await IncomingShareService.consumePending();
      expect(files.single.path, '/cache/a.pdf');
    });
  });

  group('ecosystem file sharing over the mesh', () {
    late Directory dirA;
    late Directory dirB;
    late Directory dirC;
    late EcosystemController a;
    late EcosystemController b;
    late EcosystemController c;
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
      final EcosystemController dialer = x.deviceId.compareTo(y.deviceId) < 0
          ? x
          : y;
      final EcosystemController listener = identical(dialer, x) ? y : x;
      final int? port = meshes[listener.deviceId]?.port;
      expect(port, isNotNull);
      await meshes[dialer.deviceId]!.connectToEndpoint('127.0.0.1', port!);
      await waitFor(
        () =>
            x.isConnected(y.deviceId) &&
            y.isConnected(x.deviceId) &&
            x.deviceFor(y.deviceId) != null,
        reason: 'authenticated loopback connection',
      );
    }

    Future<String> createAndJoin(
      EcosystemController creator,
      List<EcosystemController> members, {
      String name = 'File Table',
    }) async {
      final Ecosystem? created = await creator.createEcosystem(
        name: name,
        deviceIds: [
          for (final EcosystemController member in members) member.deviceId,
        ],
      );
      expect(created, isNotNull);
      final String ecosystemId = created!.id;
      for (final EcosystemController member in members) {
        await waitFor(() => member.incomingInvitations.isNotEmpty);
        await member.acceptInvitation(member.incomingInvitations.single.id);
        await waitFor(
          () =>
              creator.ecosystemById(ecosystemId)?.contains(member.deviceId) ??
              false,
          reason: 'membership to reach the creator',
        );
      }
      await creator.openTable(ecosystemId);
      for (final EcosystemController member in members) {
        await member.openTable(ecosystemId);
      }
      return ecosystemId;
    }

    setUp(() async {
      dirA = await Directory.systemTemp.createTemp('amethyst_share_a');
      dirB = await Directory.systemTemp.createTemp('amethyst_share_b');
      dirC = await Directory.systemTemp.createTemp('amethyst_share_c');
      meshes = {};
      stores = {};
      controllers = [];
      a = await start(dirA);
      b = await start(dirB);
      c = await start(dirC);
      await connect(a, b);
    });

    tearDown(() async {
      for (final EcosystemController controller in controllers) {
        controller.dispose();
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await deleteDirectory(dirA);
      await deleteDirectory(dirB);
      await deleteDirectory(dirC);
    });

    test(
      'a shared file appears as an attachment and transfers real bytes',
      () async {
        final String ecosystemId = await createAndJoin(a, [b]);
        final Uint8List bytes = testBytes(140 * 1024 + 77);
        final Directory sourceDir = await Directory.systemTemp.createTemp(
          'amethyst_source',
        );
        addTearDown(() => deleteDirectory(sourceDir));
        final File source = File('${sourceDir.path}/Field Notes.pdf');
        await source.writeAsBytes(bytes);

        expect(
          await a.shareFile(
            ecosystemId,
            source.path,
            displayName: 'Field Notes.pdf',
            mimeType: 'application/pdf',
          ),
          isTrue,
        );
        await waitFor(
          () => b
              .messagesFor(ecosystemId)
              .any((ChatMessage m) => m.kind == MessageKind.file),
          reason: 'attachment message to reach B',
        );
        final ChatMessage attachmentMessage = b
            .messagesFor(ecosystemId)
            .singleWhere((ChatMessage m) => m.kind == MessageKind.file);
        final FileAttachment attachment = attachmentMessage.attachment!;
        expect(attachment.name, 'Field Notes.pdf');
        expect(attachment.size, bytes.length);
        expect(attachment.category, FileCategory.document);
        expect(attachment.ownerDeviceId, a.deviceId);
        expect(b.hasLocalFile(ecosystemId, attachment.fileId), isFalse);
        expect(b.downloadState(ecosystemId, attachment.fileId), isNull);

        expect(await b.downloadFile(ecosystemId, attachment.fileId), isTrue);
        await waitFor(
          () =>
              b.downloadState(ecosystemId, attachment.fileId)?.phase ==
              DownloadPhase.completed,
          reason: 'download to finish',
        );
        final DownloadState state = b.downloadState(
          ecosystemId,
          attachment.fileId,
        )!;
        expect(state.savedPath, isNotNull);
        expect(b.hasLocalFile(ecosystemId, attachment.fileId), isTrue);
        final File local = b.localFile(ecosystemId, attachment.fileId)!;
        expect(await local.readAsBytes(), bytes);
        final File saved = File(state.savedPath!);
        expect(await saved.exists(), isTrue);
        expect(await saved.readAsBytes(), bytes);

        await waitFor(
          () => a
              .messagesFor(ecosystemId)
              .any(
                (ChatMessage m) =>
                    m.kind == MessageKind.file &&
                    m.status == MessageStatus.delivered,
              ),
          reason: 'delivery acknowledgement for the attachment message',
        );

        // Restart B from disk: the attachment message keeps its metadata.
        final EcosystemController restarted = EcosystemController(
          storageDirectory: dirB,
          secretStore: stores[dirB.path],
          enableMesh: false,
        );
        controllers.add(restarted);
        await restarted.initialize();
        await restarted.openTable(ecosystemId);
        final ChatMessage reloaded = restarted
            .messagesFor(ecosystemId)
            .singleWhere((ChatMessage m) => m.kind == MessageKind.file);
        expect(reloaded.attachment?.fileId, attachment.fileId);
        expect(reloaded.attachment?.sha256, attachment.sha256);
        expect(restarted.hasLocalFile(ecosystemId, attachment.fileId), isTrue);
      },
    );

    test(
      'a 10 MiB file transfers byte-for-byte with the pipelined protocol',
      () async {
        final String ecosystemId = await createAndJoin(a, [b]);
        final Uint8List bytes = testBytes(10 * 1024 * 1024 + 123);
        final Directory sourceDir = await Directory.systemTemp.createTemp(
          'amethyst_source',
        );
        addTearDown(() => deleteDirectory(sourceDir));
        final File source = File('${sourceDir.path}/large.bin');
        await source.writeAsBytes(bytes);
        final Stopwatch watch = Stopwatch()..start();
        expect(await a.shareFile(ecosystemId, source.path), isTrue);
        await waitFor(
          () => b
              .messagesFor(ecosystemId)
              .any((ChatMessage m) => m.kind == MessageKind.file),
          reason: 'large attachment metadata to reach B',
        );
        final FileAttachment attachment = b
            .messagesFor(ecosystemId)
            .singleWhere((ChatMessage m) => m.kind == MessageKind.file)
            .attachment!;
        expect(attachment.size, bytes.length);
        expect(await b.downloadFile(ecosystemId, attachment.fileId), isTrue);
        await waitFor(
          () =>
              b.downloadState(ecosystemId, attachment.fileId)?.phase ==
              DownloadPhase.completed,
          reason: 'large download to finish',
          timeout: const Duration(seconds: 60),
        );
        watch.stop();
        final File local = b.localFile(ecosystemId, attachment.fileId)!;
        final Uint8List received = await local.readAsBytes();
        expect(received.length, bytes.length);
        expect(received, bytes);
        expect(attachment.sha256.length, 64);
        // Print timing so a benchmark run can record the observed throughput.
        // ignore: avoid_print
        print('10 MiB transfer completed in ${watch.elapsedMilliseconds} ms');
      },
    );

    test('a non-member cannot request ecosystem files', () async {
      final String ecosystemId = await createAndJoin(a, const []);
      final Directory sourceDir = await Directory.systemTemp.createTemp(
        'amethyst_source',
      );
      addTearDown(() => deleteDirectory(sourceDir));
      final File source = File('${sourceDir.path}/private.txt');
      await source.writeAsString('members only');
      expect(await a.shareFile(ecosystemId, source.path), isTrue);
      final FileAttachment attachment = a
          .messagesFor(ecosystemId)
          .singleWhere((ChatMessage m) => m.kind == MessageKind.file)
          .attachment!;
      expect(
        await meshes[b.deviceId]!.send(a.deviceId, 'fileReq', {
          'ecosystemId': ecosystemId,
          'fileId': attachment.fileId,
          'fromOffset': 0,
        }),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(b.hasLocalFile(ecosystemId, attachment.fileId), isFalse);
      expect(b.downloadState(ecosystemId, attachment.fileId), isNull);

      // A traversal attempt is ignored and never reaches a frame handler error.
      await meshes[b.deviceId]!.send(a.deviceId, 'fileReq', {
        'ecosystemId': ecosystemId,
        'fileId': '../../identity.json',
        'fromOffset': 0,
      });
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(a.error, isNull);
    });

    test('ecosystem isolation keeps attachments in their own table', () async {
      final String first = await createAndJoin(a, [b], name: 'First Table');
      final Ecosystem? second = await a.createEcosystem(
        name: 'Second Table',
        deviceIds: [b.deviceId],
      );
      final String secondId = second!.id;
      await waitFor(() => b.incomingInvitations.isNotEmpty);
      await b.acceptInvitation(b.incomingInvitations.single.id);
      await waitFor(
        () => a.ecosystemById(secondId)?.contains(b.deviceId) ?? false,
      );
      await a.openTable(secondId);
      await b.openTable(secondId);

      final Directory sourceDir = await Directory.systemTemp.createTemp(
        'amethyst_source',
      );
      addTearDown(() => deleteDirectory(sourceDir));
      final File source = File('${sourceDir.path}/only-first.txt');
      await source.writeAsString('belongs to the first table');
      expect(await a.shareFile(first, source.path), isTrue);
      await waitFor(
        () => b
            .messagesFor(first)
            .any((ChatMessage m) => m.kind == MessageKind.file),
      );
      final FileAttachment attachment = b
          .messagesFor(first)
          .singleWhere((ChatMessage m) => m.kind == MessageKind.file)
          .attachment!;
      expect(
        b
            .messagesFor(secondId)
            .where((ChatMessage m) => m.kind == MessageKind.file),
        isEmpty,
      );
      // The same file ID is not part of the other ecosystem.
      expect(await b.downloadFile(secondId, attachment.fileId), isFalse);
      expect(b.hasLocalFile(secondId, attachment.fileId), isFalse);
      expect(
        b.downloadState(secondId, attachment.fileId)?.phase,
        DownloadPhase.failed,
      );
      // The real ecosystem still downloads normally.
      expect(await b.downloadFile(first, attachment.fileId), isTrue);
      await waitFor(
        () =>
            b.downloadState(first, attachment.fileId)?.phase ==
            DownloadPhase.completed,
      );
    });

    test(
      'a downloaded file can be served after the owner disconnects',
      () async {
        await connect(b, c);
        await connect(a, c);
        final String ecosystemId = await createAndJoin(a, [b, c]);
        final Directory sourceDir = await Directory.systemTemp.createTemp(
          'amethyst_source',
        );
        addTearDown(() => deleteDirectory(sourceDir));
        final Uint8List bytes = testBytes(80 * 1024);
        final File source = File('${sourceDir.path}/replicated.bin');
        await source.writeAsBytes(bytes);
        expect(await a.shareFile(ecosystemId, source.path), isTrue);
        await waitFor(
          () =>
              b
                  .messagesFor(ecosystemId)
                  .any((ChatMessage m) => m.kind == MessageKind.file) &&
              c
                  .messagesFor(ecosystemId)
                  .any((ChatMessage m) => m.kind == MessageKind.file),
          reason: 'attachment metadata to reach both members',
        );
        final FileAttachment attachment = b
            .messagesFor(ecosystemId)
            .singleWhere((ChatMessage m) => m.kind == MessageKind.file)
            .attachment!;

        expect(await b.downloadFile(ecosystemId, attachment.fileId), isTrue);
        await waitFor(
          () =>
              b.downloadState(ecosystemId, attachment.fileId)?.phase ==
              DownloadPhase.completed,
          reason: 'B download to finish',
        );
        // B announces that it now holds the file.
        await Future<void>.delayed(const Duration(milliseconds: 300));

        // The original owner leaves the network.
        controllers.remove(a);
        a.dispose();
        await waitFor(
          () => !b.isConnected(a.deviceId) && !c.isConnected(a.deviceId),
          reason: 'owner disconnected',
        );

        expect(await c.downloadFile(ecosystemId, attachment.fileId), isTrue);
        await waitFor(
          () =>
              c.downloadState(ecosystemId, attachment.fileId)?.phase ==
              DownloadPhase.completed,
          reason: 'C download from B to finish',
        );
        expect(
          await c.localFile(ecosystemId, attachment.fileId)!.readAsBytes(),
          bytes,
        );
        expect(
          c.downloadState(ecosystemId, attachment.fileId)?.savedPath,
          isNotNull,
        );
      },
    );
  });
}
