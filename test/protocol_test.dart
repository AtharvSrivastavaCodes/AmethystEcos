import 'dart:convert';

import 'package:amethystecos/data/net/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a signed frame verifies and carries its body', () async {
    final DeviceCrypto crypto = await DeviceCrypto.generate();
    final String encoded = await crypto.signFrame(
      type: 'msg',
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      nonce: Wire.randomNonce(),
      body: {'messageId': 'msg_1', 'body': 'hello'},
    );

    final Map<String, Object?> raw = Map<String, Object?>.from(
      jsonDecode(encoded) as Map,
    );
    final IncomingFrame? frame = await verifyIncomingFrame(
      raw: raw,
      senderPublicKey: crypto.publicKeyBytes,
      guard: FrameReplayGuard(),
    );

    expect(frame, isNotNull);
    expect(frame!.type, 'msg');
    expect(frame.from, crypto.deviceId);
    expect(frame.string('body'), 'hello');
  });

  test('a tampered body is rejected', () async {
    final DeviceCrypto crypto = await DeviceCrypto.generate();
    final String encoded = await crypto.signFrame(
      type: 'msg',
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      nonce: Wire.randomNonce(),
      body: {'messageId': 'msg_1', 'body': 'hello'},
    );

    final Map<String, Object?> raw = Map<String, Object?>.from(
      jsonDecode(encoded) as Map,
    );
    raw['b'] = {'messageId': 'msg_1', 'body': 'goodbye'};

    expect(
      await verifyIncomingFrame(
        raw: raw,
        senderPublicKey: crypto.publicKeyBytes,
        guard: FrameReplayGuard(),
      ),
      isNull,
    );
  });

  test('a frame signed by another key is rejected', () async {
    final DeviceCrypto sender = await DeviceCrypto.generate();
    final DeviceCrypto attacker = await DeviceCrypto.generate();
    final String encoded = await sender.signFrame(
      type: 'msg',
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      nonce: Wire.randomNonce(),
      body: {'body': 'hello'},
    );

    final Map<String, Object?> raw = Map<String, Object?>.from(
      jsonDecode(encoded) as Map,
    );

    expect(
      await verifyIncomingFrame(
        raw: raw,
        senderPublicKey: attacker.publicKeyBytes,
        guard: FrameReplayGuard(),
      ),
      isNull,
    );
  });

  test('the same nonce cannot be replayed', () async {
    final DeviceCrypto crypto = await DeviceCrypto.generate();
    final String encoded = await crypto.signFrame(
      type: 'msg',
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      nonce: Wire.randomNonce(),
      body: {'body': 'hello'},
    );
    final Map<String, Object?> raw = Map<String, Object?>.from(
      jsonDecode(encoded) as Map,
    );
    final FrameReplayGuard guard = FrameReplayGuard();

    expect(
      await verifyIncomingFrame(
        raw: raw,
        senderPublicKey: crypto.publicKeyBytes,
        guard: guard,
      ),
      isNotNull,
    );
    expect(
      await verifyIncomingFrame(
        raw: raw,
        senderPublicKey: crypto.publicKeyBytes,
        guard: guard,
      ),
      isNull,
    );
  });

  test('a stale frame is rejected', () async {
    final DeviceCrypto crypto = await DeviceCrypto.generate();
    final DateTime stale = DateTime.now().subtract(
      Duration(seconds: Wire.clockSkewSeconds + 60),
    );
    final String encoded = await crypto.signFrame(
      type: 'msg',
      timestampMs: stale.millisecondsSinceEpoch,
      nonce: Wire.randomNonce(),
      body: {'body': 'later'},
    );
    final Map<String, Object?> raw = Map<String, Object?>.from(
      jsonDecode(encoded) as Map,
    );

    expect(
      await verifyIncomingFrame(
        raw: raw,
        senderPublicKey: crypto.publicKeyBytes,
        guard: FrameReplayGuard(),
      ),
      isNull,
    );
  });
}
