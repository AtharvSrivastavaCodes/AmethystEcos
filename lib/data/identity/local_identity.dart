import 'dart:convert';
import 'dart:io';

import '../../core/platform/app_platform.dart';
import '../net/protocol.dart';

/// This installation's persistent identity.
///
/// The Ed25519 seed lives in the app support directory. It is never sent to
/// other devices and never leaves the machine. Only the public key is shared.
class LocalIdentity {
  const LocalIdentity({
    required this.crypto,
    required this.name,
    required this.platform,
    required this.osVersion,
    required this.createdAt,
  });

  final DeviceCrypto crypto;
  final String name;
  final AppPlatform platform;
  final String osVersion;
  final DateTime createdAt;

  String get deviceId => crypto.deviceId;
  String get publicKeyBase64 => crypto.publicKeyBase64;

  Map<String, Object?> toJson(List<int> seed) => {
    'version': 1,
    'deviceId': deviceId,
    'name': name,
    'platform': platform.storageKey,
    'osVersion': osVersion,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'publicKey': publicKeyBase64,
    'seed': seed,
  };
}

/// Loads the identity or creates one on first launch.
abstract final class IdentityService {
  static Future<LocalIdentity> loadOrCreate(File file) async {
    if (await file.exists()) {
      final Map<String, Object?> data = await _read(file);
      final Object? seed = data['seed'];
      if (seed is List && seed.isNotEmpty) {
        final DeviceCrypto crypto = await DeviceCrypto.fromSeed([
          for (final Object? byte in seed) (byte as num).toInt(),
        ]);
        final String? storedId = data['deviceId'] as String?;
        // A tampered or truncated key must not silently change identity.
        if (storedId == null || storedId == crypto.deviceId) {
          return LocalIdentity(
            crypto: crypto,
            name: (data['name'] as String?) ?? defaultDeviceName(),
            platform: AppPlatformInfo.fromStorageKey(
              data['platform'] as String?,
            ),
            osVersion: (data['osVersion'] as String?) ?? _osVersion(),
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              (data['createdAt'] as num?)?.toInt() ??
                  DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
      }
    }

    final DeviceCrypto crypto = await DeviceCrypto.generate();
    final LocalIdentity identity = LocalIdentity(
      crypto: crypto,
      name: defaultDeviceName(),
      platform: currentPlatform(),
      osVersion: _osVersion(),
      createdAt: DateTime.now(),
    );
    await _write(file, identity);
    return identity;
  }

  static Future<void> _write(File file, LocalIdentity identity) async {
    await file.parent.create(recursive: true);
    final List<int> seed = await identity.crypto.extractSeed();
    final File tmp = File('${file.path}.tmp');
    await tmp.writeAsString(_encode(identity.toJson(seed)), flush: true);
    await tmp.rename(file.path);
  }

  static Future<Map<String, Object?>> _read(File file) async {
    try {
      final Object? decoded = _decode(await file.readAsString());
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } on Object {
      // A corrupt identity file is replaced rather than crashing the app.
    }
    return const {};
  }

  static String _encode(Map<String, Object?> value) => jsonEncode(value);

  static Object? _decode(String value) => jsonDecode(value);

  static String defaultDeviceName() {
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
    final String raw = Platform.operatingSystemVersion.trim();
    if (raw.isEmpty) return currentPlatform().label;
    return raw.length > 90 ? raw.substring(0, 90) : raw;
  }
}
