import 'dart:io';

import '../models/chat_message.dart';
import '../models/ecosystem.dart';
import '../models/ecosystem_device.dart';
import '../models/invitation.dart';
import 'repository_types.dart';

/// Web preview repository. Browsers cannot open SQLite through FFI, so state
/// lives in memory while the page is open. The web build is a UI preview only.
Future<AppRepository> openAppRepository({Directory? directory}) async {
  return _MemoryAppRepository(directory);
}

class _MemoryAppRepository implements AppRepository {
  _MemoryAppRepository(this.directory);

  final Directory? directory;

  List<Ecosystem> _ecosystems = [];
  List<Invitation> _invitations = [];
  Map<String, Object?> _settings = {};
  final Map<String, ChatMessage> _messages = {};
  final Map<String, Map<String, int>> _syncCursors = {};
  final Map<String, EcosystemDevice> _knownDevices = {};

  @override
  File get identityFile => File('${directory?.path ?? '.'}/identity.json');

  @override
  Future<void> close() async {}

  @override
  Future<PersistedState> loadState() async => PersistedState(
    ecosystems: List<Ecosystem>.of(_ecosystems),
    invitations: List<Invitation>.of(_invitations),
    settings: Map<String, Object?>.of(_settings),
  );

  @override
  Future<void> saveState({
    required Iterable<Ecosystem> ecosystems,
    required Iterable<Invitation> invitations,
    required Map<String, Object?> settings,
  }) async {
    _ecosystems = ecosystems.toList();
    _invitations = invitations.toList();
    _settings = Map<String, Object?>.of(settings);
    final Set<String> alive = {for (final Ecosystem e in _ecosystems) e.id};
    _messages.removeWhere((_, ChatMessage m) => !alive.contains(m.ecosystemId));
    _syncCursors.removeWhere((String eco, _) => !alive.contains(eco));
  }

  @override
  Future<void> appendMessage(ChatMessage message) async {
    _messages.putIfAbsent(message.id, () => message);
    if (message.seq > 0) {
      final Map<String, int> cursors = _syncCursors.putIfAbsent(
        message.ecosystemId,
        () => <String, int>{},
      );
      final int current = cursors[message.senderId] ?? 0;
      if (message.seq > current) cursors[message.senderId] = message.seq;
    }
  }

  Iterable<ChatMessage> _forEcosystem(String ecosystemId) =>
      _messages.values
          .where((ChatMessage m) => m.ecosystemId == ecosystemId)
          .toList()
        ..sort((ChatMessage a, ChatMessage b) {
          final int byTime = a.createdAt.compareTo(b.createdAt);
          return byTime != 0 ? byTime : a.id.compareTo(b.id);
        });

  @override
  Future<bool> containsMessage(String ecosystemId, String messageId) async {
    final ChatMessage? message = _messages[messageId];
    return message != null && message.ecosystemId == ecosystemId;
  }

  @override
  Future<ChatMessage?> loadMessage(
    String ecosystemId,
    String messageId, {
    required String mineDeviceId,
  }) async {
    final ChatMessage? message = _messages[messageId];
    if (message == null || message.ecosystemId != ecosystemId) return null;
    return _withMine(message, mineDeviceId);
  }

  @override
  Future<List<ChatMessage>> loadUnreadIncoming(
    String ecosystemId,
    String localDeviceId,
  ) async {
    return [
      for (final ChatMessage message in _forEcosystem(ecosystemId))
        if (message.senderId != localDeviceId &&
            !message.readBy.contains(localDeviceId))
          _withMine(message, localDeviceId),
    ];
  }

  @override
  Future<int> unreadCount(String ecosystemId, String localDeviceId) async {
    final List<ChatMessage> unread = await loadUnreadIncoming(
      ecosystemId,
      localDeviceId,
    );
    return unread.length;
  }

  @override
  Future<void> updateMessageStatus(
    String ecosystemId,
    String messageId,
    MessageStatus status,
  ) async {
    final ChatMessage? message = _messages[messageId];
    if (message == null || message.ecosystemId != ecosystemId) return;
    _messages[messageId] = message.copyWith(status: status);
  }

  @override
  Future<void> updateMessageState(
    String ecosystemId,
    String messageId, {
    required MessageStatus status,
    required List<String> deliveredTo,
    required List<String> readBy,
  }) async {
    final ChatMessage? message = _messages[messageId];
    if (message == null || message.ecosystemId != ecosystemId) return;
    _messages[messageId] = message.copyWith(
      status: status,
      deliveredTo: deliveredTo.toSet(),
      readBy: readBy.toSet(),
    );
  }

  @override
  Future<List<LocalReadReceipt>> loadLocalReadReceipts(
    String ecosystemId,
    String localDeviceId,
  ) async {
    return [
      for (final ChatMessage message in _forEcosystem(ecosystemId))
        if (message.senderId != localDeviceId &&
            message.readBy.contains(localDeviceId))
          LocalReadReceipt(messageId: message.id, senderId: message.senderId),
    ];
  }

  ChatMessage _withMine(ChatMessage message, String mineDeviceId) {
    return message.copyWith(mine: message.senderId == mineDeviceId);
  }

  @override
  Future<List<ChatMessage>> loadLatest(
    String ecosystemId, {
    required String mineDeviceId,
    int limit = 60,
  }) async {
    final List<ChatMessage> all = _forEcosystem(ecosystemId).toList();
    final List<ChatMessage> page = all.length <= limit
        ? all
        : all.sublist(all.length - limit);
    return [
      for (final ChatMessage message in page) _withMine(message, mineDeviceId),
    ];
  }

  @override
  Future<List<ChatMessage>> loadOlder(
    String ecosystemId, {
    required String mineDeviceId,
    required String oldestId,
    int limit = 60,
  }) async {
    final List<ChatMessage> all = _forEcosystem(ecosystemId).toList();
    final int index = all.indexWhere((ChatMessage m) => m.id == oldestId);
    if (index <= 0) return const [];
    final int start = index - limit < 0 ? 0 : index - limit;
    return [
      for (final ChatMessage message in all.sublist(start, index))
        _withMine(message, mineDeviceId),
    ];
  }

  @override
  Future<List<MessageMeta>> loadMessageIndex(String ecosystemId) async {
    return [
      for (final ChatMessage message in _forEcosystem(ecosystemId))
        MessageMeta(
          id: message.id,
          senderId: message.senderId,
          seq: message.seq,
        ),
    ];
  }

  @override
  Future<Map<String, int>> maxSequences(String ecosystemId) async {
    final Map<String, int> result = {};
    for (final ChatMessage message in _forEcosystem(ecosystemId)) {
      if (message.seq <= 0) continue;
      final int current = result[message.senderId] ?? 0;
      if (message.seq > current) result[message.senderId] = message.seq;
    }
    return result;
  }

  @override
  Future<List<ChatMessage>> messagesAfter(
    String ecosystemId,
    String senderId,
    int afterSeq, {
    required String mineDeviceId,
    int limit = 200,
  }) async {
    final List<ChatMessage> matches =
        _forEcosystem(ecosystemId)
            .where(
              (ChatMessage m) => m.senderId == senderId && m.seq > afterSeq,
            )
            .toList()
          ..sort((ChatMessage a, ChatMessage b) => a.seq.compareTo(b.seq));
    return [
      for (final ChatMessage message in matches.take(limit))
        _withMine(message, mineDeviceId),
    ];
  }

  @override
  Future<void> deleteMessages(String ecosystemId) async {
    _messages.removeWhere(
      (_, ChatMessage message) => message.ecosystemId == ecosystemId,
    );
    _syncCursors.remove(ecosystemId);
  }

  @override
  Future<void> removeEcosystemAtomically(String ecosystemId) async {
    _ecosystems.removeWhere((Ecosystem e) => e.id == ecosystemId);
    _invitations.removeWhere((Invitation i) => i.ecosystemId == ecosystemId);
    _messages.removeWhere(
      (_, ChatMessage message) => message.ecosystemId == ecosystemId,
    );
    _syncCursors.remove(ecosystemId);
  }

  @override
  Future<Map<String, int>> loadSyncCursors(String ecosystemId) async =>
      Map<String, int>.of(_syncCursors[ecosystemId] ?? const {});

  @override
  Future<void> upsertKnownDevice(EcosystemDevice device) async {
    if (!device.isSelf) _knownDevices[device.id] = device;
  }

  @override
  Future<void> removeKnownDevice(String deviceId) async {
    _knownDevices.remove(deviceId);
  }

  @override
  Future<List<EcosystemDevice>> loadKnownDevices() async =>
      _knownDevices.values.toList();

  @override
  Future<void> pruneKnownDevices({int olderThanDays = 7}) async {
    final Set<String> members = {
      for (final Ecosystem ecosystem in _ecosystems)
        for (final EcosystemMember member in ecosystem.members) member.deviceId,
    };
    final DateTime cutoff = DateTime.now().subtract(
      Duration(days: olderThanDays),
    );
    _knownDevices.removeWhere(
      (String id, EcosystemDevice device) =>
          device.lastSeen.isBefore(cutoff) && !members.contains(id),
    );
  }
}
