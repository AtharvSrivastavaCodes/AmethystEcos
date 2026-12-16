import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/chat_message.dart';
import '../models/ecosystem.dart';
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

/// Local, offline-first storage.
///
/// The state file holds ecosystems, invitations and settings. Chat messages
/// live in an append-only JSONL file per ecosystem, so sending a message is a
/// small append and chat history is read a page at a time instead of loading
/// every conversation into memory.
class AppRepository {
  AppRepository(this.directory);

  final Directory directory;

  static Future<AppRepository> open({Directory? directory}) async {
    if (directory != null) {
      await directory.create(recursive: true);
      return AppRepository(directory);
    }
    final Directory base = await getApplicationSupportDirectory();
    final Directory root = Directory('${base.path}/amethystecos');
    await root.create(recursive: true);
    return AppRepository(root);
  }

  File get identityFile => File('${directory.path}/identity.json');
  File get _stateFile => File('${directory.path}/state.json');

  Future<PersistedState> loadState() async {
    try {
      if (!await _stateFile.exists()) return PersistedState.empty();
      final Object? decoded = jsonDecode(await _stateFile.readAsString());
      if (decoded is! Map) return PersistedState.empty();
      final Map<String, Object?> data = Map<String, Object?>.from(decoded);

      final Object? ecosystems = data['ecosystems'];
      final Object? invitations = data['invitations'];
      final Object? settings = data['settings'];

      return PersistedState(
        ecosystems: [
          if (ecosystems is List)
            for (final Object? item in ecosystems)
              if (item is Map)
                Ecosystem.fromJson(Map<String, Object?>.from(item)),
        ],
        invitations: [
          if (invitations is List)
            for (final Object? item in invitations)
              if (item is Map)
                Invitation.fromJson(Map<String, Object?>.from(item)),
        ],
        settings: settings is Map
            ? Map<String, Object?>.from(settings)
            : const {},
      );
    } on Object {
      // Never let a damaged state file prevent the app from starting.
      return PersistedState.empty();
    }
  }

  Future<void> saveState({
    required Iterable<Ecosystem> ecosystems,
    required Iterable<Invitation> invitations,
    required Map<String, Object?> settings,
  }) async {
    final String encoded = jsonEncode({
      'version': 1,
      'ecosystems': [
        for (final Ecosystem ecosystem in ecosystems) ecosystem.toJson(),
      ],
      'invitations': [
        for (final Invitation invite in invitations) invite.toJson(),
      ],
      'settings': settings,
    });
    await _writeAtomic(_stateFile, encoded);
  }

  Future<void> _writeAtomic(File file, String contents) async {
    await file.parent.create(recursive: true);
    final File tmp = File('${file.path}.tmp');
    await tmp.writeAsString(contents, flush: true);
    await tmp.rename(file.path);
  }
}

/// Append-only message log for one ecosystem.
class MessageLog {
  MessageLog(this.directory);

  final Directory directory;

  File fileFor(String ecosystemId) {
    final String safe = ecosystemId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${directory.path}/messages/$safe.jsonl');
  }

  Future<void> append(ChatMessage message) async {
    final File file = fileFor(message.ecosystemId);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode(message.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  /// Newest [limit] messages, oldest first.
  Future<List<ChatMessage>> loadLatest(
    String ecosystemId, {
    required String mineDeviceId,
    int limit = 60,
  }) async {
    final List<ChatMessage> all = await _readAll(ecosystemId, mineDeviceId);
    if (all.length <= limit) return all;
    return all.sublist(all.length - limit);
  }

  /// Up to [limit] messages older than [oldestId].
  Future<List<ChatMessage>> loadOlder(
    String ecosystemId, {
    required String mineDeviceId,
    required String oldestId,
    int limit = 60,
  }) async {
    final List<ChatMessage> all = await _readAll(ecosystemId, mineDeviceId);
    final int index = all.indexWhere(
      (ChatMessage message) => message.id == oldestId,
    );
    if (index <= 0) return const [];
    final int start = index - limit < 0 ? 0 : index - limit;
    return all.sublist(start, index);
  }

  /// Removes the local history when an ecosystem is left or deleted.
  Future<void> delete(String ecosystemId) async {
    final File file = fileFor(ecosystemId);
    if (await file.exists()) await file.delete();
  }

  Future<List<ChatMessage>> _readAll(
    String ecosystemId,
    String mineDeviceId,
  ) async {
    final File file = fileFor(ecosystemId);
    if (!await file.exists()) return const [];
    final List<ChatMessage> messages = [];
    final Set<String> seen = {};
    try {
      for (final String line in await file.readAsLines()) {
        if (line.isEmpty) continue;
        try {
          final Object? decoded = jsonDecode(line);
          if (decoded is! Map) continue;
          final ChatMessage message = ChatMessage.fromJson(
            Map<String, Object?>.from(decoded),
            mineDeviceId: mineDeviceId,
          );
          // A message is appended once, but tolerate a repeated line after a
          // crash so the conversation never shows duplicates.
          if (seen.add(message.id)) messages.add(message);
        } on Object {
          continue;
        }
      }
    } on Object {
      return const [];
    }
    return messages;
  }
}
