import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Wire constants and the signed frame format shared by every device.
///
/// Discovery beacons are unauthenticated hints. Every frame sent over TCP is
/// signed with the sender's Ed25519 key, and a device ID is the fingerprint of
/// that key, so a discovered address is never treated as proof of identity.
abstract final class Wire {
  static const int version = 1;
  static const String appTag = 'amethystecos';
  static const int discoveryPort = 45231;

  /// Preferred TCP listener port. A stable port lets firewall and router rules
  /// allow inbound connections; if the port is already in use the mesh falls
  /// back to an ephemeral port and advertises it in its beacons.
  static const int connectionPort = 45232;
  static const int discoveryIntervalSeconds = 4;
  static const int peerTimeoutSeconds = 15;
  static const int clockSkewSeconds = 300;
  static const int maxFrameBytes = 512 * 1024;
  static const Duration invitationLifetime = Duration(hours: 24);

  static String canonical(
    String type,
    String from,
    int timestampMs,
    String nonce,
    Object? body,
  ) {
    return '$appTag|$version|$type|$from|$timestampMs|$nonce|${jsonEncode(body)}';
  }

  /// Canonical bytes signed by the original author of a chat or file message.
  ///
  /// A relay signs the outer frame with its own key, so the receiver needs a
  /// separate author signature to prove who wrote the message. Every field
  /// that affects what is shown, stored or synced is covered.
  static String canonicalMessage({
    required String messageId,
    required String ecosystemId,
    required String senderId,
    required int seq,
    required int sentAt,
    required String kind,
    required String body,
    Map<String, Object?>? attachment,
  }) {
    return '$appTag|msg|$version|${jsonEncode([messageId, ecosystemId, senderId, seq, sentAt, kind, body, attachment])}';
  }

  /// Canonical bytes signed by the device that actually acknowledged a message
  /// or reported that it was read. A relay forwards the original signature.
  static String canonicalReceipt({
    required String type,
    required String authorId,
    required String ecosystemId,
    required List<String> messageIds,
  }) {
    return '$appTag|receipt|$version|${jsonEncode([type, authorId, ecosystemId, messageIds])}';
  }

  static String randomNonce([int bytes = 12]) {
    final Random random = Random.secure();
    final List<int> data = List<int>.generate(
      bytes,
      (_) => random.nextInt(256),
    );
    return base64UrlEncode(data).replaceAll('=', '');
  }

  static String encodeFrame(Map<String, Object?> frame) => jsonEncode(frame);
}

/// A device's cryptographic identity: an Ed25519 key pair whose public key
/// fingerprint is the persistent device ID.
class DeviceCrypto {
  DeviceCrypto._(this._keyPair, this.publicKeyBytes, this.deviceId);

  static final Ed25519 _algorithm = Ed25519();

  final KeyPair _keyPair;
  final Uint8List publicKeyBytes;
  final String deviceId;

  static Future<DeviceCrypto> fromSeed(List<int> seed) async {
    final KeyPair pair = await _algorithm.newKeyPairFromSeed(seed);
    return _fromKeyPair(pair);
  }

  static Future<DeviceCrypto> generate() async {
    final KeyPair pair = await _algorithm.newKeyPair();
    return _fromKeyPair(pair);
  }

  static Future<DeviceCrypto> _fromKeyPair(KeyPair pair) async {
    final KeyPairData data = await pair.extract();
    if (data is! SimpleKeyPairData) {
      throw StateError('Ed25519 key pair expected');
    }
    final Uint8List bytes = Uint8List.fromList(data.publicKey.bytes);
    return DeviceCrypto._(pair, bytes, await fingerprint(bytes));
  }

  /// 128-bit fingerprint of a public key, base64url without padding.
  static Future<String> fingerprint(List<int> publicKey) async {
    final Hash hash = await Sha256().hash(publicKey);
    return base64UrlEncode(hash.bytes.sublist(0, 16)).replaceAll('=', '');
  }

  String get publicKeyBase64 => base64Encode(publicKeyBytes);

  Future<List<int>> extractSeed() async {
    final KeyPairData data = await _keyPair.extract();
    if (data is! SimpleKeyPairData) {
      throw StateError('Ed25519 key pair expected');
    }
    return data.bytes;
  }

  Future<String> sign(String message) async {
    final Signature signature = await _algorithm.sign(
      utf8.encode(message),
      keyPair: _keyPair,
    );
    return base64Encode(signature.bytes);
  }

  /// Signs a frame body and returns the complete JSON frame.
  Future<String> signFrame({
    required String type,
    required int timestampMs,
    required String nonce,
    required Object? body,
  }) async {
    final String signed = Wire.canonical(
      type,
      deviceId,
      timestampMs,
      nonce,
      body,
    );
    return Wire.encodeFrame({
      't': type,
      'f': deviceId,
      'ts': timestampMs,
      'n': nonce,
      'b': body,
      's': await sign(signed),
    });
  }

  static Future<bool> verify({
    required String message,
    required String signatureBase64,
    required List<int> publicKeyBytes,
  }) async {
    try {
      return await _algorithm.verify(
        utf8.encode(message),
        signature: Signature(
          base64Decode(signatureBase64),
          publicKey: SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519),
        ),
      );
    } on Object {
      return false;
    }
  }
}

/// A verified frame that arrived from a peer.
class IncomingFrame {
  const IncomingFrame({
    required this.type,
    required this.from,
    required this.body,
  });

  final String type;
  final String from;
  final Map<String, Object?> body;

  String? string(String key) {
    final Object? value = body[key];
    return value is String ? value : null;
  }

  int? integer(String key) {
    final Object? value = body[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  Map<String, Object?>? objectMap(String key) {
    final Object? value = body[key];
    if (value is! Map) return null;
    return Map<String, Object?>.from(value);
  }

  List<Map<String, Object?>>? objectList(String key) {
    final Object? value = body[key];
    if (value is! List) return null;
    return [
      for (final Object? item in value)
        if (item is Map) Map<String, Object?>.from(item),
    ];
  }
}

/// Rejects replayed and stale frames per peer.
///
/// Frames older than [Wire.clockSkewSeconds] are refused so a captured frame
/// cannot be replayed later, and each nonce is accepted only once.
class FrameReplayGuard {
  FrameReplayGuard({this.maxNoncesPerPeer = 512});

  final int maxNoncesPerPeer;
  final Map<String, List<String>> _seen = {};

  bool accept(String from, String nonce) {
    final List<String> seen = _seen.putIfAbsent(from, () => <String>[]);
    if (seen.contains(nonce)) return false;
    seen.add(nonce);
    if (seen.length > maxNoncesPerPeer) {
      seen.removeRange(0, seen.length - maxNoncesPerPeer);
    }
    return true;
  }

  void forget(String from) => _seen.remove(from);
}

/// Verifies the signature, freshness and nonce of an incoming frame.
Future<IncomingFrame?> verifyIncomingFrame({
  required Map<String, Object?> raw,
  required List<int> senderPublicKey,
  required FrameReplayGuard guard,
  DateTime? now,
}) async {
  final Object? type = raw['t'];
  final Object? from = raw['f'];
  final Object? timestamp = raw['ts'];
  final Object? nonce = raw['n'];
  final Object? body = raw['b'];
  final Object? signature = raw['s'];

  if (type is! String ||
      from is! String ||
      nonce is! String ||
      signature is! String) {
    return null;
  }
  if (timestamp is! int || body is! Map) {
    return null;
  }

  final DateTime current = now ?? DateTime.now();
  final DateTime sentAt = DateTime.fromMillisecondsSinceEpoch(timestamp);
  if (current.difference(sentAt).abs() >
      const Duration(seconds: Wire.clockSkewSeconds)) {
    return null;
  }

  final String canonical = Wire.canonical(type, from, timestamp, nonce, body);
  final bool valid = await DeviceCrypto.verify(
    message: canonical,
    signatureBase64: signature,
    publicKeyBytes: senderPublicKey,
  );
  if (!valid) return null;
  if (!guard.accept(from, nonce)) return null;

  return IncomingFrame(
    type: type,
    from: from,
    body: Map<String, Object?>.from(body),
  );
}
