import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'local_encrypted_store_io.dart';
import 'secret_store.dart';

/// Production secure store for native targets.
///
/// Linux talks to the native `io.amethystecos/secure_store` channel, which
/// uses the libsecret C API, activates an available Secret Service provider
/// and returns errors as method-channel errors. The flutter_secure_storage
/// plugin is not used on Linux because its native implementation can abort
/// the process when no Secret Service is running.
///
/// If Linux has no usable Secret Service provider, a local AES-256-GCM sealed
/// store with 0600 permissions is used so the app can still start. The seed
/// is not written in clear text, and it is moved into the desktop keyring
/// automatically when a provider becomes available.
///
/// Android, Windows and macOS keep using flutter_secure_storage, which maps to
/// the Android Keystore, Windows Credential Manager / DPAPI and Keychain.
class PlatformSecretStore implements SecretStore {
  PlatformSecretStore([this._localFallback]);

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    lOptions: LinuxOptions(),
    wOptions: WindowsOptions(),
  );

  final LinuxSecretStore _linux = LinuxSecretStore();
  LocalEncryptedSecretStore? _localFallback;

  bool get _useLinux => Platform.isLinux;

  Future<LocalEncryptedSecretStore> _fallbackStore() async {
    final LocalEncryptedSecretStore? existing = _localFallback;
    if (existing != null) return existing;
    final Directory base = await getApplicationSupportDirectory();
    final LocalEncryptedSecretStore created = LocalEncryptedSecretStore(
      directory: Directory('${base.path}/amethystecos'),
    );
    _localFallback = created;
    return created;
  }

  @override
  Future<String?> read(String key) async {
    if (!_useLinux) return _storage.read(key: key);
    try {
      final String? value = await _linux.read(key);
      if (value != null) return value;
      final LocalEncryptedSecretStore fallback = await _fallbackStore();
      final String? fallbackValue = await fallback.read(key);
      if (fallbackValue == null) return null;
      // A provider is available now: move the seed into the keyring.
      try {
        await _linux.write(key, fallbackValue);
        await fallback.delete(key);
      } on SecureStorageUnavailable {
        // Keep the fallback until the keyring can accept the write.
      }
      return fallbackValue;
    } on SecureStorageUnavailable {
      final LocalEncryptedSecretStore fallback = await _fallbackStore();
      return fallback.read(key);
    }
  }

  @override
  Future<void> write(String key, String value) async {
    if (!_useLinux) {
      await _storage.write(key: key, value: value);
      return;
    }
    try {
      await _linux.write(key, value);
      final LocalEncryptedSecretStore fallback = await _fallbackStore();
      await fallback.delete(key);
    } on SecureStorageUnavailable {
      final LocalEncryptedSecretStore fallback = await _fallbackStore();
      await fallback.write(key, value);
    }
  }

  @override
  Future<void> delete(String key) async {
    if (!_useLinux) {
      await _storage.delete(key: key);
      return;
    }
    try {
      await _linux.delete(key);
    } on SecureStorageUnavailable {
      // Still remove any local fallback copy below.
    }
    final LocalEncryptedSecretStore fallback = await _fallbackStore();
    await fallback.delete(key);
  }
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
