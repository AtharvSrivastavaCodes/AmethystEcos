import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'secret_store.dart';

/// Encrypted local fallback used on Linux when no Secret Service provider is
/// available.
///
/// The private seed is never written in clear text. Values are sealed with
/// AES-256-GCM under a random per-installation key. Both files are restricted
/// to the current user (mode 0600) and live next to the identity metadata.
/// This is a fallback, not a replacement for the desktop keyring: when the
/// Secret Service becomes available again, the seed is moved into it.
class LocalEncryptedSecretStore implements SecretStore {
  LocalEncryptedSecretStore({required this.directory});

  final Directory directory;

  static const int _keyBytes = 32;
  static const int _nonceBytes = 12;
  static const int _macBytes = 16;
  static const int _formatVersion = 1;
  static const String _keyFileName = 'device_secrets.key';
  static const String _dataFileName = 'device_secrets.dat';

  static final AesGcm _aes = AesGcm.with256bits();

  File get _keyFile => File('${directory.path}/$_keyFileName');
  File get _dataFile => File('${directory.path}/$_dataFileName');

  @override
  Future<String?> read(String key) async {
    try {
      if (!await _dataFile.exists()) return null;
      final Map<String, String> items = await _readItems();
      final String? payload = items[key];
      if (payload == null) return null;
      final SecretKey secretKey = await _loadKey(createIfMissing: false);
      return await _decrypt(payload, secretKey, key);
    } on SecureStorageUnavailable {
      rethrow;
    } on Object catch (error) {
      throw SecureStorageUnavailable('Local encrypted key storage: $error');
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _ensureDirectory();
      final SecretKey secretKey = await _loadKey(createIfMissing: true);
      final Map<String, String> items = await _readItems();
      items[key] = await _encrypt(value, secretKey, key);
      await _writeItems(items);
    } on SecureStorageUnavailable {
      rethrow;
    } on Object catch (error) {
      throw SecureStorageUnavailable('Local encrypted key storage: $error');
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      if (!await _dataFile.exists()) return;
      final Map<String, String> items = await _readItems();
      if (items.remove(key) == null) return;
      await _writeItems(items);
    } on SecureStorageUnavailable {
      rethrow;
    } on Object catch (error) {
      throw SecureStorageUnavailable('Local encrypted key storage: $error');
    }
  }

  Future<void> _ensureDirectory() async {
    await directory.create(recursive: true);
    _restrict(directory.path, '700');
  }

  Future<SecretKey> _loadKey({required bool createIfMissing}) async {
    if (await _keyFile.exists()) {
      final List<int> bytes = await _keyFile.readAsBytes();
      if (bytes.length != _keyBytes) {
        throw const SecureStorageUnavailable(
          'The local encrypted key file is damaged.',
        );
      }
      _restrict(_keyFile.path, '600');
      return SecretKey(bytes);
    }
    if (!createIfMissing) {
      throw const SecureStorageUnavailable(
        'The local encrypted key file is missing.',
      );
    }
    final List<int> bytes = _randomBytes(_keyBytes);
    await _atomicWrite(_keyFile, bytes);
    return SecretKey(bytes);
  }

  Future<Map<String, String>> _readItems() async {
    if (!await _dataFile.exists()) return <String, String>{};
    final String text = await _dataFile.readAsString();
    try {
      final Object? decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const FormatException('Not a map');
      }
      final Object? version = decoded['version'];
      final Object? rawItems = decoded['items'];
      if (version != _formatVersion || rawItems is! Map) {
        throw const FormatException('Unsupported format');
      }
      final Map<String, String> items = <String, String>{};
      for (final MapEntry<Object?, Object?> entry in rawItems.entries) {
        if (entry.key is! String || entry.value is! String) {
          throw const FormatException('Invalid item');
        }
        items[entry.key as String] = entry.value as String;
      }
      return items;
    } on FormatException {
      throw const SecureStorageUnavailable(
        'The local encrypted key data is damaged.',
      );
    }
  }

  Future<void> _writeItems(Map<String, String> items) async {
    await _ensureDirectory();
    final String encoded = jsonEncode({
      'version': _formatVersion,
      'items': items,
    });
    await _atomicWrite(_dataFile, utf8.encode(encoded));
  }

  Future<void> _atomicWrite(File file, List<int> bytes) async {
    await file.parent.create(recursive: true);
    final File tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    _restrict(tmp.path, '600');
    await tmp.rename(file.path);
    _restrict(file.path, '600');
  }

  Future<String> _encrypt(String value, SecretKey secretKey, String aad) async {
    final List<int> nonce = _randomBytes(_nonceBytes);
    final SecretBox box = await _aes.encrypt(
      utf8.encode(value),
      secretKey: secretKey,
      nonce: nonce,
      aad: utf8.encode(aad),
    );
    return base64Encode(<int>[...nonce, ...box.mac.bytes, ...box.cipherText]);
  }

  Future<String> _decrypt(
    String payload,
    SecretKey secretKey,
    String aad,
  ) async {
    final List<int> raw;
    try {
      raw = base64Decode(payload);
    } on FormatException {
      throw const SecureStorageUnavailable(
        'The local encrypted key data is damaged.',
      );
    }
    if (raw.length < _nonceBytes + _macBytes) {
      throw const SecureStorageUnavailable(
        'The local encrypted key data is damaged.',
      );
    }
    final List<int> nonce = raw.sublist(0, _nonceBytes);
    final List<int> mac = raw.sublist(_nonceBytes, _nonceBytes + _macBytes);
    final List<int> cipherText = raw.sublist(_nonceBytes + _macBytes);
    final List<int> clear = await _aes.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: secretKey,
      aad: utf8.encode(aad),
    );
    return utf8.decode(clear);
  }

  static List<int> _randomBytes(int length) {
    final Random random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }

  static void _restrict(String path, String mode) {
    if (Platform.isWindows) return;
    try {
      final ProcessResult result = Process.runSync('chmod', <String>[
        mode,
        path,
      ]);
      if (result.exitCode != 0) {
        throw SecureStorageUnavailable(
          'Could not restrict permissions on the local encrypted key store.',
        );
      }
    } on SecureStorageUnavailable {
      rethrow;
    } on Object catch (error) {
      throw SecureStorageUnavailable(
        'Could not restrict permissions on the local encrypted key store: '
        '$error',
      );
    }
  }
}
