import 'dart:convert';
import 'dart:io';

import 'package:amethystecos/data/identity/platform_secret_store_io.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _channel = MethodChannel('io.amethystecos/secure_store');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<MethodCall> calls = [];
  Future<Object?> Function(MethodCall call)? handler;

  setUp(() {
    calls.clear();
    handler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (MethodCall call) async {
          calls.add(call);
          return handler!(call);
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('MemorySecretStore', () {
    test('writes, reads and deletes keys', () async {
      final MemorySecretStore store = MemorySecretStore();
      expect(await store.read('a'), isNull);
      await store.write('a', 'one');
      expect(await store.read('a'), 'one');
      await store.delete('a');
      expect(await store.read('a'), isNull);
    });
  });

  group('LinuxSecretStore', () {
    test('read and write send map arguments and persist values', () async {
      final Map<String, String> items = {};
      handler = (MethodCall call) async {
        if (call.method == 'readLegacy') {
          expect(call.arguments, isNull);
          return null;
        }
        final Map<Object?, Object?> args =
            call.arguments as Map<Object?, Object?>;
        switch (call.method) {
          case 'read':
            expect(args['key'], isA<String>());
            return items[args['key']];
          case 'write':
            expect(args['key'], isA<String>());
            expect(args['value'], isA<String>());
            items[args['key'] as String] = args['value'] as String;
            return null;
          case 'delete':
            items.remove(args['key']);
            return null;
        }
        return null;
      };

      final LinuxSecretStore store = LinuxSecretStore();
      expect(await store.read('seed'), isNull);
      await store.write('seed', '[1,2,3]');
      expect(await store.read('seed'), '[1,2,3]');
      expect(items['seed'], '[1,2,3]');
      await store.delete('seed');
      expect(await store.read('seed'), isNull);
      expect(calls.map((MethodCall c) => c.method), [
        'read',
        'readLegacy',
        'write',
        'read',
        'delete',
        'read',
        'readLegacy',
      ]);
    });

    test('reads a seed written by the previous single-item format', () async {
      handler = (MethodCall call) async {
        if (call.method == 'read') return null;
        if (call.method == 'readLegacy') {
          return jsonEncode({
            'amethystecos.device.seed.v1.abc': '[9,8,7]',
            'other': 'x',
          });
        }
        return null;
      };
      final LinuxSecretStore store = LinuxSecretStore();
      expect(await store.read('amethystecos.device.seed.v1.abc'), '[9,8,7]');
      expect(await store.read('missing'), isNull);
    });

    test('locked keyring becomes a clear secure-storage error', () async {
      handler = (MethodCall call) async {
        throw PlatformException(code: 'KeyringLocked', message: 'locked');
      };
      final LinuxSecretStore store = LinuxSecretStore();
      await expectLater(
        store.read('seed'),
        throwsA(
          isA<SecureStorageUnavailable>().having(
            (SecureStorageUnavailable e) => e.toString(),
            'message',
            contains('locked'),
          ),
        ),
      );
    });

    test('missing Secret Service becomes a recoverable error', () async {
      handler = (MethodCall call) async {
        throw PlatformException(
          code: 'SecureStorageUnavailable',
          message: 'The Secret Service keyring is not running.',
        );
      };
      final LinuxSecretStore store = LinuxSecretStore();
      await expectLater(
        store.write('seed', '[1]'),
        throwsA(
          isA<SecureStorageUnavailable>().having(
            (SecureStorageUnavailable e) => e.toString(),
            'message',
            contains('Secret Service'),
          ),
        ),
      );
    });

    test('invalid arguments are rejected, not ignored', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
      // The real channel returns PlatformException for bad arguments.
      handler = (MethodCall call) async {
        throw PlatformException(
          code: 'BadArguments',
          message: 'Secure storage arguments must be a map.',
        );
      };
      final LinuxSecretStore store = LinuxSecretStore();
      await expectLater(
        store.read('seed'),
        throwsA(isA<SecureStorageUnavailable>()),
      );
    });
  });

  group('guardSecureStorage', () {
    test('turns plugin errors into SecureStorageUnavailable', () async {
      await expectLater(
        guardSecureStorage<void>(
          () async => throw PlatformException(code: 'Libsecret error'),
        ),
        throwsA(isA<SecureStorageUnavailable>()),
      );
    });

    test('lets successful values through', () async {
      expect(await guardSecureStorage(() async => 'ok'), 'ok');
    });
  });

  group('startup recovery', () {
    test('a storage failure is reported and can be retried', () async {
      final Directory dir = await Directory.systemTemp.createTemp(
        'amethyst_store_recovery',
      );
      addTearDown(() => dir.delete(recursive: true));
      final _FlakySecretStore store = _FlakySecretStore();
      final EcosystemController controller = EcosystemController(
        storageDirectory: dir,
        secretStore: store,
        enableMesh: false,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.error, contains('Secure key storage'));
      expect(controller.identity, isNull);
      expect(controller.needsOnboarding, isFalse);

      store.fail = false;
      await controller.retryInitialize();
      expect(controller.error, isNull);
      expect(controller.identity, isNotNull);
      expect(controller.deviceId, isNotEmpty);
      expect(controller.needsOnboarding, isTrue);
    });
  });
}

class _FlakySecretStore implements SecretStore {
  bool fail = true;
  final MemorySecretStore _inner = MemorySecretStore();

  @override
  Future<String?> read(String key) async {
    if (fail) {
      throw const SecureStorageUnavailable('Secret Service is not running.');
    }
    return _inner.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (fail) {
      throw const SecureStorageUnavailable('Secret Service is not running.');
    }
    await _inner.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (fail) {
      throw const SecureStorageUnavailable('Secret Service is not running.');
    }
    await _inner.delete(key);
  }
}
