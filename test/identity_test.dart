import 'dart:convert';
import 'dart:io';

import 'package:amethystecos/data/identity/local_identity.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/net/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late MemorySecretStore secrets;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('amethyst_identity');
    secrets = MemorySecretStore();
    file = File('${directory.path}/identity.json');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('identity is created once and reused on the next launch', () async {
    final LocalIdentity first = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    final LocalIdentity second = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );

    expect(second.deviceId, first.deviceId);
    expect(second.publicKeyBase64, first.publicKeyBase64);
    expect(first.deviceId, isNotEmpty);
    expect(first.name, isNotEmpty);

    // The device ID really is the fingerprint of the advertised key.
    expect(
      await DeviceCrypto.fingerprint(first.crypto.publicKeyBytes),
      first.deviceId,
    );
  });

  test(
    'the private seed is kept in secure storage, not identity.json',
    () async {
      final LocalIdentity identity = await IdentityService.loadOrCreate(
        file,
        secrets: secrets,
      );
      final Map<String, Object?> metadata =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      final String seedKey = await IdentityService.seedKeyFor(file);

      expect(metadata.containsKey('seed'), isFalse);
      expect(metadata['deviceId'], identity.deviceId);
      expect(metadata['publicKey'], identity.publicKeyBase64);
      expect(await secrets.read(seedKey), isNotNull);
      expect(await secrets.read(seedKey), isNot(contains(identity.deviceId)));
    },
  );

  test('renaming keeps the device ID and keys', () async {
    final LocalIdentity first = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    await IdentityService.saveMetadata(
      file,
      first.copyWith(name: 'Nave\'s Phone'),
    );

    final LocalIdentity reloaded = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    expect(reloaded.name, 'Nave\'s Phone');
    expect(reloaded.deviceId, first.deviceId);
    expect(reloaded.publicKeyBase64, first.publicKeyBase64);
  });

  test('a legacy file-based seed is moved into secure storage', () async {
    final DeviceCrypto crypto = await DeviceCrypto.generate();
    final List<int> seed = await crypto.extractSeed();
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'deviceId': crypto.deviceId,
        'name': 'Old Device',
        'platform': 'linux',
        'osVersion': 'test',
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'publicKey': crypto.publicKeyBase64,
        'seed': seed,
      }),
    );

    final LocalIdentity migrated = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    final Map<String, Object?> metadata =
        jsonDecode(await file.readAsString()) as Map<String, Object?>;
    final String seedKey = await IdentityService.seedKeyFor(file);

    expect(migrated.deviceId, crypto.deviceId);
    expect(migrated.name, 'Old Device');
    expect(metadata.containsKey('seed'), isFalse);
    expect(await secrets.read(seedKey), isNotNull);

    final LocalIdentity second = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    expect(second.deviceId, crypto.deviceId);
  });

  test('a signature from the saved identity verifies after reload', () async {
    final LocalIdentity first = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    final LocalIdentity second = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );

    final String message = 'amethystecos|1|test|payload';
    final String signature = await first.crypto.sign(message);

    expect(
      await DeviceCrypto.verify(
        message: message,
        signatureBase64: signature,
        publicKeyBytes: second.crypto.publicKeyBytes,
      ),
      isTrue,
    );
    expect(
      await DeviceCrypto.verify(
        message: '$message tampered',
        signatureBase64: signature,
        publicKeyBytes: second.crypto.publicKeyBytes,
      ),
      isFalse,
    );
  });

  test('a corrupt identity file is rebuilt from the secure seed', () async {
    final LocalIdentity first = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    await file.writeAsString('{not json');

    final LocalIdentity identity = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    expect(identity.deviceId, first.deviceId);

    final LocalIdentity reloaded = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    expect(reloaded.deviceId, identity.deviceId);
  });

  test(
    'a temporary secure-storage failure keeps the existing identity',
    () async {
      final LocalIdentity first = await IdentityService.loadOrCreate(
        file,
        secrets: secrets,
      );
      final String before = await file.readAsString();

      await expectLater(
        IdentityService.loadOrCreate(file, secrets: _FailingSecretStore()),
        throwsA(isA<SecureStorageUnavailable>()),
      );

      expect(await file.readAsString(), before);
      final LocalIdentity reloaded = await IdentityService.loadOrCreate(
        file,
        secrets: secrets,
      );
      expect(reloaded.deviceId, first.deviceId);
      expect(reloaded.publicKeyBase64, first.publicKeyBase64);
    },
  );

  test('missing seed does not silently replace an existing identity', () async {
    final LocalIdentity first = await IdentityService.loadOrCreate(
      file,
      secrets: secrets,
    );
    final String seedKey = await IdentityService.seedKeyFor(file);
    await secrets.delete(seedKey);

    await expectLater(
      IdentityService.loadOrCreate(file, secrets: secrets),
      throwsA(isA<SecureStorageUnavailable>()),
    );

    final Map<String, Object?> metadata =
        jsonDecode(await file.readAsString()) as Map<String, Object?>;
    expect(metadata['deviceId'], first.deviceId);
    expect(metadata['publicKey'], first.publicKeyBase64);
  });
}

class _FailingSecretStore implements SecretStore {
  @override
  Future<String?> read(String key) async {
    throw const SecureStorageUnavailable('The keyring is locked.');
  }

  @override
  Future<void> write(String key, String value) async {
    throw const SecureStorageUnavailable('The keyring is locked.');
  }

  @override
  Future<void> delete(String key) async {
    throw const SecureStorageUnavailable('The keyring is locked.');
  }
}
