import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secret_store.dart';

/// Production secure store for native targets.
///
/// Linux talks to the native `io.amethystecos/secure_store` channel, which
/// uses the libsecret C API and returns errors as method-channel errors. The
/// flutter_secure_storage plugin is not used on Linux because its native
/// implementation can abort the process when no Secret Service is running.
///
/// Android, Windows and macOS keep using flutter_secure_storage, which maps to
/// the Android Keystore, Windows Credential Manager / DPAPI and Keychain.
class PlatformSecretStore implements SecretStore {
  PlatformSecretStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(),
            lOptions: LinuxOptions(),
            wOptions: WindowsOptions(),
          );

  final FlutterSecureStorage _storage;
  final LinuxSecretStore _linux = LinuxSecretStore();

  bool get _useLinux => Platform.isLinux;

  @override
  Future<String?> read(String key) =>
      _useLinux ? _linux.read(key) : _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _useLinux
      ? _linux.write(key, value)
      : _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) =>
      _useLinux ? _linux.delete(key) : _storage.delete(key: key);
}

/// Linux Secret Service storage through the app's native channel.
class LinuxSecretStore implements SecretStore {
  static const MethodChannel _channel = MethodChannel(
    'io.amethystecos/secure_store',
  );

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      if (error.code == 'KeyringLocked') {
        throw const SecureStorageUnavailable(
          'The login keyring is locked. Unlock it and try again.',
        );
      }
      throw SecureStorageUnavailable(
        error.message ?? 'Secret Service is not available.',
      );
    } on MissingPluginException {
      throw const SecureStorageUnavailable(
        'The Linux secure storage channel is not registered.',
      );
    }
  }

  @override
  Future<String?> read(String key) async {
    final String? value = await _invoke<String>('read', {'key': key});
    if (value != null) return value;

    // One-time migration from the single JSON item written by earlier
    // releases (flutter_secure_storage_linux). The seed stays in the keyring;
    // it is copied into a per-key item on the next write.
    final String? legacy = await _invoke<String>('readLegacy');
    if (legacy == null || legacy.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(legacy);
      if (decoded is Map) {
        final Object? found = decoded[key];
        if (found is String) return found;
      }
    } on Object {
      // A damaged legacy item is ignored; the user can create a new identity.
    }
    return null;
  }

  @override
  Future<void> write(String key, String value) async {
    await _invoke<void>('write', {'key': key, 'value': value});
  }

  @override
  Future<void> delete(String key) async {
    await _invoke<void>('delete', {'key': key});
  }
}
