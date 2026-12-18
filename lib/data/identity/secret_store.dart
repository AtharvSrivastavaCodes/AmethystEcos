import 'package:flutter/services.dart';

export 'platform_secret_store_stub.dart'
    if (dart.library.io) 'platform_secret_store_io.dart';

/// Platform-backed storage for private key material.
///
/// The Ed25519 seed never goes into the ordinary configuration or database
/// files. Implementations map to the operating system's credential store:
/// Android Keystore-backed encrypted storage, Windows Credential Manager
/// (DPAPI), Linux Secret Service (libsecret) and macOS Keychain.
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// In-memory store used by tests and by throwaway preview runs.
class MemorySecretStore implements SecretStore {
  MemorySecretStore([Map<String, String>? initial]) : _values = {...?initial};

  final Map<String, String> _values;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

/// Thrown when the operating system's secure store cannot be read or written.
/// The message is shown to the user, so it never contains key material.
class SecureStorageUnavailable implements Exception {
  const SecureStorageUnavailable(this.cause);

  final Object cause;

  @override
  String toString() => 'Secure key storage is unavailable. $cause';
}

/// Runs a secure-store operation and turns plugin failures into one clear
/// error instead of leaking a platform exception to the UI.
Future<T> guardSecureStorage<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on PlatformException catch (error) {
    throw SecureStorageUnavailable(error);
  } on MissingPluginException catch (error) {
    throw SecureStorageUnavailable(error);
  }
}
