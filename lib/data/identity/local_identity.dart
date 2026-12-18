import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../core/constants/app_info.dart';
import '../../core/platform/app_platform.dart';
import '../net/protocol.dart';
import 'secret_store.dart';

/// This installation's persistent identity.
///
/// The Ed25519 seed lives only in the operating system's secure store. The
/// metadata file holds the public fields (device ID, name, platform, app and
/// protocol versions, timestamps) and never contains the private key.
class LocalIdentity {
  const LocalIdentity({
    required this.crypto,
    required this.name,
    required this.platform,
    required this.osVersion,
    required this.createdAt,
    this.lastSeenAt,
    this.appVersion = AppInfo.version,
    this.protocolVersion = Wire.version,
  });

  final DeviceCrypto crypto;
  final String name;
  final AppPlatform platform;
  final String osVersion;
  final DateTime createdAt;
  final DateTime? lastSeenAt;
  final String appVersion;
  final int protocolVersion;

  String get deviceId => crypto.deviceId;
  String get publicKeyBase64 => crypto.publicKeyBase64;

  LocalIdentity copyWith({
    String? name,
    String? osVersion,
    DateTime? lastSeenAt,
  }) {
    return LocalIdentity(
      crypto: crypto,
      name: name ?? this.name,
      platform: platform,
      osVersion: osVersion ?? this.osVersion,
      createdAt: createdAt,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      appVersion: appVersion,
      protocolVersion: protocolVersion,
    );
  }

  /// Public metadata written to `identity.json`. It deliberately has no seed.
  Map<String, Object?> toJson() => {
    'version': 2,
    'deviceId': deviceId,
    'name': name,
    'platform': platform.storageKey,
    'osVersion': osVersion,
    'appVersion': appVersion,
    'protocolVersion': protocolVersion,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'lastSeenAt': lastSeenAt?.millisecondsSinceEpoch,
    'publicKey': publicKeyBase64,
  };
}

/// Loads the identity or creates one on first launch.
abstract final class IdentityService {
  static const int _seedVersion = 1;

  static Future<String> seedKeyFor(File file) async {
    final Hash hash = await Sha256().hash(utf8.encode(file.absolute.path));
    final String suffix = hash.bytes
        .sublist(0, 12)
        .map((int byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return 'amethystecos.device.seed.v$_seedVersion.$suffix';
  }

  static Future<LocalIdentity> loadOrCreate(
    File file, {
    SecretStore? secrets,
  }) async {
    final SecretStore store = secrets ?? PlatformSecretStore();
    final String seedKey = await seedKeyFor(file);
    final String? storedSeed = await guardSecureStorage(
      () => store.read(seedKey),
    );
    final Map<String, Object?> metadata = await _read(file);

    DeviceCrypto? crypto;
    if (storedSeed != null && storedSeed.isNotEmpty) {
      final List<int>? seed = _decodeSeed(storedSeed);
      if (seed != null) crypto = await DeviceCrypto.fromSeed(seed);
    }

    if (crypto == null) {
      // One-time migration from the older file-based identity. The seed is
      // moved into the secure store, then removed from the metadata file.
      final List<int>? legacySeed = _legacySeed(metadata);
      if (legacySeed != null) {
        crypto = await DeviceCrypto.fromSeed(legacySeed);
        await guardSecureStorage(
          () => store.write(seedKey, jsonEncode(legacySeed)),
        );
      }
    }

    final DateTime now = DateTime.now();
    if (crypto != null) {
      final LocalIdentity identity = _identityFrom(
        crypto: crypto,
        metadata: metadata,
        now: now,
      );
      await saveMetadata(file, identity);
      return identity;
    }

    // Never replace an existing device identity just because secure storage
    // is temporarily unavailable. Generating a new key pair would change the
    // device ID and lose access to existing ecosystems.
    if (_hasStoredIdentity(metadata)) {
      throw const SecureStorageUnavailable(
        'The existing device identity could not be read from secure storage. '
        'Unlock the system keyring or restore its backup, then try again.',
      );
    }

    crypto = await DeviceCrypto.generate();
    final List<int> seed = await crypto.extractSeed();
    await guardSecureStorage(() => store.write(seedKey, jsonEncode(seed)));
    final LocalIdentity identity = _newIdentity(crypto: crypto, now: now);
    await saveMetadata(file, identity);
    return identity;
  }

  /// Creates an identity that lives only in memory for the web preview, where
  /// browsers have no file system or OS keyring. Nothing persists on reload.
  static Future<LocalIdentity> loadOrCreateInMemory({
    SecretStore? secrets,
  }) async {
    final SecretStore store = secrets ?? PlatformSecretStore();
    const String seedKey = 'amethystecos.device.seed.memory';
    final String? storedSeed = await guardSecureStorage(
      () => store.read(seedKey),
    );
    DeviceCrypto? crypto;
    if (storedSeed != null && storedSeed.isNotEmpty) {
      final List<int>? seed = _decodeSeed(storedSeed);
      if (seed != null) crypto = await DeviceCrypto.fromSeed(seed);
    }
    final DateTime now = DateTime.now();
    if (crypto == null) {
      crypto = await DeviceCrypto.generate();
      final List<int> seed = await crypto.extractSeed();
      await guardSecureStorage(() => store.write(seedKey, jsonEncode(seed)));
    }
    return _newIdentity(crypto: crypto, now: now);
  }

  static LocalIdentity _newIdentity({
    required DeviceCrypto crypto,
    required DateTime now,
  }) {
    return LocalIdentity(
      crypto: crypto,
      name: defaultDeviceName(),
      platform: currentPlatform(),
      osVersion: _osVersion(),
      createdAt: now,
      lastSeenAt: now,
      appVersion: AppInfo.version,
      protocolVersion: Wire.version,
    );
  }

  /// Writes only public metadata. The seed is never part of this file.
  static Future<void> saveMetadata(File file, LocalIdentity identity) async {
    await file.parent.create(recursive: true);
    final File tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(identity.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  static LocalIdentity _identityFrom({
    required DeviceCrypto crypto,
    required Map<String, Object?> metadata,
    required DateTime now,
  }) {
    final String? storedId = metadata['deviceId'] as String?;
    final bool idMatches = storedId == null || storedId == crypto.deviceId;
    final String storedName = (metadata['name'] as String?)?.trim() ?? '';
    return LocalIdentity(
      crypto: crypto,
      name: storedName.isEmpty ? defaultDeviceName() : storedName,
      platform: idMatches
          ? AppPlatformInfo.fromStorageKey(metadata['platform'] as String?)
          : currentPlatform(),
      osVersion: idMatches
          ? ((metadata['osVersion'] as String?) ?? _osVersion())
          : _osVersion(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (metadata['createdAt'] as num?)?.toInt() ?? now.millisecondsSinceEpoch,
      ),
      lastSeenAt: now,
      appVersion: AppInfo.version,
      protocolVersion: Wire.version,
    );
  }

  static List<int>? _decodeSeed(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List && decoded.length == 32) {
        return [for (final Object? value in decoded) (value as num).toInt()];
      }
    } on Object {
      // Fall through: a damaged seed is not trusted.
    }
    return null;
  }

  static bool _hasStoredIdentity(Map<String, Object?> metadata) {
    final Object? id = metadata['deviceId'];
    final Object? key = metadata['publicKey'];
    return (id is String && id.isNotEmpty) || (key is String && key.isNotEmpty);
  }

  static List<int>? _legacySeed(Map<String, Object?> metadata) {
    final Object? seed = metadata['seed'];
    if (seed is List && seed.length == 32) {
      if (seed.every((Object? byte) => byte is num)) {
        return [for (final Object? byte in seed) (byte as num).toInt()];
      }
    }
    return null;
  }

  static Future<Map<String, Object?>> _read(File file) async {
    try {
      if (!await file.exists()) return const {};
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } on Object {
      // A corrupt metadata file is rebuilt from the secure seed when possible.
    }
    return const {};
  }

  static String defaultDeviceName() {
    if (kIsWeb) return 'My web device';
    try {
      final String host = Platform.localHostname.trim();
      if (host.isNotEmpty && host.toLowerCase() != 'localhost') {
        return host.length > 40 ? host.substring(0, 40) : host;
      }
    } on Object {
      // Android may not expose a hostname.
    }
    return switch (currentPlatform()) {
      AppPlatform.android => 'My Android device',
      AppPlatform.windows => 'My Windows PC',
      AppPlatform.linux => 'My Linux machine',
      _ => 'My device',
    };
  }

  static String _osVersion() {
    if (kIsWeb) return currentPlatform().label;
    final String raw = Platform.operatingSystemVersion.trim();
    if (raw.isEmpty) return currentPlatform().label;
    return raw.length > 90 ? raw.substring(0, 90) : raw;
  }
}
