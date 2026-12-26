import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'file_attachment.dart';

/// Delivery and read state of a message from the sender's point of view.
///
/// - [queued]/[sent]: waiting for a delivery acknowledgement (clock icon).
/// - [delivered]: every intended recipient acknowledged delivery (two grey
///   ticks).
/// - [seen]: at least one recipient viewed the message in a group (one blue
///   tick), or the only recipient viewed it in a one-to-one table.
/// - [seenAll]: every intended recipient in a group viewed the message (two
///   blue ticks).
enum MessageStatus { queued, sent, delivered, seen, seenAll }

enum MessageKind { text, file }

/// One message in an ecosystem's Amethyst Table.
///
/// [kind] is stored as a string so future content types can be added without
/// changing the persisted format. [seq] is the sender's monotonic
/// per-ecosystem sequence number, used for sync cursors so missing messages
/// are found without relying on timestamps alone.
///
/// A file message keeps its attachment metadata in [attachment] and its
/// display name in [body]. Older text messages and older databases load
/// unchanged.
@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.ecosystemId,
    required this.senderId,
    required this.senderName,
    required this.createdAt,
    required this.body,
    this.kind = MessageKind.text,
    this.attachment,
    this.status = MessageStatus.queued,
    this.mine = false,
    this.seq = 0,
    this.protocolVersion = 1,
    this.recipients = const [],
    this.deliveredTo = const {},
    this.readBy = const {},
    this.originSig = '',
  });

  final String id;
  final String ecosystemId;
  final String senderId;
  final String senderName;
  final DateTime createdAt;
  final String body;
  final MessageKind kind;
  final FileAttachment? attachment;
  final MessageStatus status;

  /// True for messages authored on this device.
  final bool mine;

  /// Sender-local sequence number, starting at 1.
  final int seq;

  /// Protocol version the message was written with.
  final int protocolVersion;

  /// Devices that were members (other than the sender) when the message was
  /// sent. Kept as a snapshot so later membership changes do not rewrite
  /// historical receipt states.
  final List<String> recipients;

  /// Recipients that confirmed delivery.
  final Set<String> deliveredTo;

  /// Recipients that confirmed they viewed the message. On a receiving
  /// device this holds the local device ID once the table was opened.
  final Set<String> readBy;

  /// Ed25519 signature by [senderId] over the canonical message fields.
  /// Lets any member verify a message that was relayed through another peer.
  final String originSig;

  bool get isFile => kind == MessageKind.file && attachment != null;

  ChatMessage copyWith({
    MessageStatus? status,
    bool? mine,
    List<String>? recipients,
    Set<String>? deliveredTo,
    Set<String>? readBy,
    String? originSig,
  }) {
    return ChatMessage(
      id: id,
      ecosystemId: ecosystemId,
      senderId: senderId,
      senderName: senderName,
      createdAt: createdAt,
      body: body,
      kind: kind,
      attachment: attachment,
      status: status ?? this.status,
      mine: mine ?? this.mine,
      seq: seq,
      protocolVersion: protocolVersion,
      recipients: recipients ?? this.recipients,
      deliveredTo: deliveredTo ?? this.deliveredTo,
      readBy: readBy ?? this.readBy,
      originSig: originSig ?? this.originSig,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'ecosystemId': ecosystemId,
    'senderId': senderId,
    'senderName': senderName,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'kind': kind.name,
    'body': body,
    if (attachment != null) 'attachment': attachment!.toJson(),
    'status': status.name,
    'seq': seq,
    'protocolVersion': protocolVersion,
    if (recipients.isNotEmpty) 'recipients': recipients,
    if (deliveredTo.isNotEmpty) 'deliveredTo': deliveredTo.toList(),
    if (readBy.isNotEmpty) 'readBy': readBy.toList(),
    if (originSig.isNotEmpty) 'originSig': originSig,
  };

  factory ChatMessage.fromJson(
    Map<String, Object?> json, {
    String? mineDeviceId,
  }) {
    final String senderId = (json['senderId'] as String?) ?? '';
    final String rawKind = (json['kind'] as String?) ?? MessageKind.text.name;
    final String body = (json['body'] as String?) ?? '';
    FileAttachment? attachment;
    if (rawKind == MessageKind.file.name) {
      attachment = FileAttachment.tryParse(json['attachment']);
      if (attachment == null && body.startsWith('{')) {
        try {
          attachment = FileAttachment.tryParse(jsonDecode(body));
        } on Object {
          attachment = null;
        }
      }
    }
    final bool isFile = rawKind == MessageKind.file.name && attachment != null;
    List<String> stringList(Object? raw) {
      if (raw is! List) return const [];
      return [
        for (final Object? item in raw)
          if (item is String && item.isNotEmpty) item,
      ];
    }

    return ChatMessage(
      id: json['id']! as String,
      ecosystemId: (json['ecosystemId'] as String?) ?? '',
      senderId: senderId,
      senderName: (json['senderName'] as String?) ?? 'Unknown device',
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num?)?.toInt() ?? 0,
      ),
      body: isFile ? attachment.name : body,
      kind: isFile ? MessageKind.file : MessageKind.text,
      attachment: isFile ? attachment : null,
      status: MessageStatus.values.firstWhere(
        (MessageStatus value) => value.name == json['status'],
        orElse: () => MessageStatus.sent,
      ),
      mine: mineDeviceId != null && mineDeviceId == senderId,
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      protocolVersion: (json['protocolVersion'] as num?)?.toInt() ?? 1,
      recipients: stringList(json['recipients']),
      deliveredTo: stringList(json['deliveredTo']).toSet(),
      readBy: stringList(json['readBy']).toSet(),
      originSig: (json['originSig'] as String?) ?? '',
    );
  }
}
