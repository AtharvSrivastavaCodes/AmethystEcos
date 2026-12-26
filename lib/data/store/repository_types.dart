import 'dart:io';

import '../models/chat_message.dart';
import '../models/ecosystem.dart';
import '../models/ecosystem_device.dart';
import '../models/invitation.dart';

/// Everything the app needs to restore itself after a restart.
class PersistedState {
  PersistedState({
    required this.ecosystems,
    required this.invitations,
    required this.settings,
  });

  final List<Ecosystem> ecosystems;
  final List<Invitation> invitations;
  final Map<String, Object?> settings;

  static PersistedState empty() => PersistedState(
    ecosystems: const [],
    invitations: const [],
    settings: const {},
  );
}

/// One locally read incoming message, used to resend read receipts after a
/// reconnect.
class LocalReadReceipt {
  const LocalReadReceipt({required this.messageId, required this.senderId});

  final String messageId;
  final String senderId;
}

/// Metadata row for one stored message, used for indexes and sync cursors.
class MessageMeta {
  const MessageMeta({
    required this.id,
    required this.senderId,
    required this.seq,
  });

  final String id;
  final String senderId;
  final int seq;
}

/// Local persistence contract shared by the SQLite (native) and in-memory
/// (web preview) implementations.
abstract interface class AppRepository {
  File get identityFile;

  Future<PersistedState> loadState();

  Future<void> saveState({
    required Iterable<Ecosystem> ecosystems,
    required Iterable<Invitation> invitations,
    required Map<String, Object?> settings,
  });

  Future<void> close();

  Future<void> appendMessage(ChatMessage message);

  Future<bool> containsMessage(String ecosystemId, String messageId);

  /// Loads one stored message by ID, or null when it is not in [ecosystemId].
  Future<ChatMessage?> loadMessage(
    String ecosystemId,
    String messageId, {
    required String mineDeviceId,
  });

  /// Incoming messages that [localDeviceId] has not read yet, oldest first.
  Future<List<ChatMessage>> loadUnreadIncoming(
    String ecosystemId,
    String localDeviceId,
  );

  /// Number of stored incoming messages not yet read by [localDeviceId].
  Future<int> unreadCount(String ecosystemId, String localDeviceId);

  Future<void> updateMessageStatus(
    String ecosystemId,
    String messageId,
    MessageStatus status,
  );

  /// Persists the delivery/read receipt state of one message.
  Future<void> updateMessageState(
    String ecosystemId,
    String messageId, {
    required MessageStatus status,
    required List<String> deliveredTo,
    required List<String> readBy,
  });

  /// Incoming messages that [localDeviceId] has already read, so read receipts
  /// can be sent again after the peer reconnects.
  Future<List<LocalReadReceipt>> loadLocalReadReceipts(
    String ecosystemId,
    String localDeviceId,
  );

  Future<List<ChatMessage>> loadLatest(
    String ecosystemId, {
    required String mineDeviceId,
    int limit = 60,
  });

  Future<List<ChatMessage>> loadOlder(
    String ecosystemId, {
    required String mineDeviceId,
    required String oldestId,
    int limit = 60,
  });

  Future<List<MessageMeta>> loadMessageIndex(String ecosystemId);

  Future<Map<String, int>> maxSequences(String ecosystemId);

  Future<List<ChatMessage>> messagesAfter(
    String ecosystemId,
    String senderId,
    int afterSeq, {
    required String mineDeviceId,
    int limit = 200,
  });

  Future<void> deleteMessages(String ecosystemId);

  /// Removes an ecosystem and all of its stored rows in one transaction.
  ///
  /// Used when the user leaves or deletes an ecosystem so a crash can never
  /// leave an ecosystem row without its history, or history without its
  /// ecosystem.
  Future<void> removeEcosystemAtomically(String ecosystemId);

  Future<Map<String, int>> loadSyncCursors(String ecosystemId);

  Future<void> upsertKnownDevice(EcosystemDevice device);

  Future<void> removeKnownDevice(String deviceId);

  Future<List<EcosystemDevice>> loadKnownDevices();

  Future<void> pruneKnownDevices({int olderThanDays = 7});
}
