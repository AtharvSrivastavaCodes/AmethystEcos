import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// One side's ephemeral X25519 key pair used for a single connection.
class EphemeralKey {
  EphemeralKey._(this.keyPair, this.publicKey);

  final SimpleKeyPair keyPair;
  final SimplePublicKey publicKey;

  static Future<EphemeralKey> generate() async {
    final X25519 algorithm = X25519();
    final List<int> seed = _randomBytes(32);
    final SimpleKeyPair pair = await algorithm.newKeyPairFromSeed(seed);
    return EphemeralKey._(pair, await pair.extractPublicKey());
  }

  String get publicKeyBase64 => base64Encode(publicKey.bytes);
}

List<int> _randomBytes(int length) {
  final Random random = Random.secure();
  return List<int>.generate(length, (_) => random.nextInt(256));
}

/// AES-256-GCM session cipher for one authenticated peer connection.
///
/// Two directional keys are derived with HKDF-SHA256 from the X25519 shared
/// secret, so the initiator and the responder never reuse a key/nonce pair.
/// Each direction uses a 96-bit nonce built from a counter that starts at zero
/// on a fresh connection, so nonces never repeat for one session key.
class SessionCipher {
  SessionCipher._(this._sendKey, this._receiveKey);

  final SecretKey _sendKey;
  final SecretKey _receiveKey;
  final AesGcm _aes = AesGcm.with256bits();
  int _sendCounter = 0;
  int _receiveCounter = 0;

  /// Derives the session keys after both sides proved their identity keys and
  /// exchanged ephemeral X25519 public keys.
  ///
  /// [initiator] is true for the device that dialed the connection.
  static Future<SessionCipher> derive({
    required EphemeralKey own,
    required List<int> peerPublicKey,
    required String ownDeviceId,
    required String peerDeviceId,
    required bool initiator,
  }) async {
    final X25519 algorithm = X25519();
    final SecretKey shared = await algorithm.sharedSecretKey(
      keyPair: own.keyPair,
      remotePublicKey: SimplePublicKey(peerPublicKey, type: KeyPairType.x25519),
    );

    final List<String> ids = [ownDeviceId, peerDeviceId]..sort();
    final String transcript = 'amethystecos/session/v1|${ids[0]}|${ids[1]}';
    final SecretKey material = await Hkdf(hmac: Hmac.sha256(), outputLength: 64)
        .deriveKey(
          secretKey: shared,
          nonce: utf8.encode(transcript),
          info: utf8.encode('amethystecos.aes-256-gcm'),
        );
    final List<int> bytes = await material.extractBytes();
    final SecretKey first = SecretKey(bytes.sublist(0, 32));
    final SecretKey second = SecretKey(bytes.sublist(32, 64));
    // The dialer encrypts with the first key, the listener with the second.
    return SessionCipher._(
      initiator ? first : second,
      initiator ? second : first,
    );
  }

  Future<String> encrypt(Map<String, Object?> frame) async {
    final List<int> nonce = _nonceFor(_sendCounter++);
    final SecretBox box = await _aes.encrypt(
      utf8.encode(jsonEncode(frame)),
      secretKey: _sendKey,
      nonce: nonce,
    );
    final String payload = base64Encode([
      ...nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
    return jsonEncode({'enc': payload});
  }

  /// Decrypts one envelope. Returns null when the data is malformed, is not
  /// authentic or was reordered.
  Future<Map<String, Object?>?> decrypt(String line) async {
    try {
      final Object? decoded = jsonDecode(line);
      if (decoded is! Map) return null;
      final Object? payloadValue = decoded['enc'];
      if (payloadValue is! String) return null;
      final List<int> payload = base64Decode(payloadValue);
      if (payload.length < 12 + 16) return null;
      final List<int> nonce = payload.sublist(0, 12);
      final List<int> received = _nonceFor(_receiveCounter);
      if (!_sameBytes(nonce, received)) return null;
      final List<int> mac = payload.sublist(12, 28);
      final List<int> cipherText = payload.sublist(28);
      final List<int> clear = await _aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: _receiveKey,
      );
      _receiveCounter++;
      final Object? frame = jsonDecode(utf8.decode(clear));
      if (frame is! Map) return null;
      return Map<String, Object?>.from(frame);
    } on Object {
      return null;
    }
  }

  static List<int> _nonceFor(int counter) {
    final ByteData data = ByteData(12);
    data.setUint32(0, 0);
    data.setUint32(4, 0);
    data.setUint32(8, counter);
    return data.buffer.asUint8List();
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
