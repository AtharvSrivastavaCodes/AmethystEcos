import 'dart:io';

import 'package:amethystecos/data/identity/local_identity.dart';
import 'package:amethystecos/data/net/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('amethyst_identity');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('identity is created once and reused on the next launch', () async {
    final File file = File('${directory.path}/identity.json');

    final LocalIdentity first = await IdentityService.loadOrCreate(file);
    final LocalIdentity second = await IdentityService.loadOrCreate(file);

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

  test('a signature from the saved identity verifies after reload', () async {
    final File file = File('${directory.path}/identity.json');
    final LocalIdentity first = await IdentityService.loadOrCreate(file);
    final LocalIdentity second = await IdentityService.loadOrCreate(file);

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

  test('a corrupt identity file is replaced, not trusted', () async {
    final File file = File('${directory.path}/identity.json');
    await file.writeAsString('{not json');

    final LocalIdentity identity = await IdentityService.loadOrCreate(file);
    expect(identity.deviceId, isNotEmpty);

    final LocalIdentity reloaded = await IdentityService.loadOrCreate(file);
    expect(reloaded.deviceId, identity.deviceId);
  });
}
