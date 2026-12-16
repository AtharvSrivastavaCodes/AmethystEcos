import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

/// Production adapter around [FlutterSecureStorage].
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

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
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
class SecureStorageUnavailable implements Exception {
  const SecureStorageUnavailable(this.cause);

  final Object cause;

  @override
  String toString() =>
      'Secure key storage is unavailable. Sign in to the OS keyring or '
      'credential store and restart the app. ($cause)';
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
