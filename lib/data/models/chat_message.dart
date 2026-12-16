import 'package:flutter/foundation.dart';

/// How a message reached the other members.
enum MessageStatus { queued, sent, delivered }

enum MessageKind { text }

/// One message in an ecosystem's Amethyst Table.
///
/// [kind] is stored as a string so future content types (files, camera frames)
/// can be added without changing the persisted format.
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
    this.status = MessageStatus.queued,
    this.mine = false,
  });

  final String id;
  final String ecosystemId;
  final String senderId;
  final String senderName;
  final DateTime createdAt;
  final String body;
  final MessageKind kind;
  final MessageStatus status;

  /// True for messages authored on this device.
  final bool mine;

  ChatMessage copyWith({MessageStatus? status}) {
    return ChatMessage(
      id: id,
      ecosystemId: ecosystemId,
      senderId: senderId,
      senderName: senderName,
      createdAt: createdAt,
      body: body,
      kind: kind,
      status: status ?? this.status,
      mine: mine,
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
    'status': status.name,
  };

  factory ChatMessage.fromJson(
    Map<String, Object?> json, {
    String? mineDeviceId,
  }) {
    final String senderId = (json['senderId'] as String?) ?? '';
    return ChatMessage(
      id: json['id']! as String,
      ecosystemId: (json['ecosystemId'] as String?) ?? '',
      senderId: senderId,
      senderName: (json['senderName'] as String?) ?? 'Unknown device',
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num?)?.toInt() ?? 0,
      ),
      body: (json['body'] as String?) ?? '',
      kind: MessageKind.values.firstWhere(
        (MessageKind value) => value.name == json['kind'],
        orElse: () => MessageKind.text,
      ),
      status: MessageStatus.values.firstWhere(
        (MessageStatus value) => value.name == json['status'],
        orElse: () => MessageStatus.sent,
      ),
      mine: mineDeviceId != null && mineDeviceId == senderId,
    );
  }
}
