import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/platform/app_platform.dart';
import '../models/chat_message.dart';
import '../models/ecosystem.dart';
import '../models/file_attachment.dart';
import '../models/ecosystem_device.dart';
import '../models/invitation.dart';
import 'repository_types.dart';

/// Opens the SQLite database in the application-support directory.
Future<AppRepository> openAppRepository({Directory? directory}) async {
  Directory root;
  if (directory != null) {
    root = directory;
    await root.create(recursive: true);
  } else {
    final Directory base = await getApplicationSupportDirectory();
    root = Directory('${base.path}/amethystecos');
    await root.create(recursive: true);
  }

  final Database db = sqlite3.open('${root.path}/amethystecos.db');
  try {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA busy_timeout = 5000');
    db.execute('PRAGMA journal_mode = WAL');
    final _SqliteAppRepository repository = _SqliteAppRepository._(root, db);
    repository._migrate();
    return repository;
  } on Object {
    db.close();
    rethrow;
  }
}

/// Local, offline-first storage backed by SQLite.
///
/// The database lives in the operating system's application-support directory
/// (`amethystecos.db`). Schema changes are applied in order through
/// [schemaVersion], inside transactions, and never drop user data. Old data
/// from the earlier JSON/JSONL format is imported once on first open; the old
/// files are left in place.
class _SqliteAppRepository implements AppRepository {
  _SqliteAppRepository._(this.directory, this._db);

  final Directory directory;
  final Database _db;

  static const int schemaVersion = 3;

  @override
  File get identityFile => File('${directory.path}/identity.json');

  @override
  Future<void> close() async {
    _db.close();
  }

  // ------------------------------------------------------------- migrations

  void _migrate() {
    final int current =
        _db.select('PRAGMA user_version').single.values.first as int;
    if (current > schemaVersion) {
      throw StateError(
        'This database was written by a newer version ($current > '
        '$schemaVersion). Update Amethyst Ecos before opening it.',
      );
    }
    if (current == schemaVersion) return;

    if (current < 1) {
      _db.execute('BEGIN IMMEDIATE');
      try {
        _createSchemaV1();
        _db.execute('COMMIT');
      } on Object {
        _db.execute('ROLLBACK');
        rethrow;
      }
    }
    if (current < 2) {
      _migrateToV2();
    }
    if (current < 3) {
      _migrateToV3();
    }
    if (current < 1) {
      // Import in its own transactions, then record the version. If the
      // import fails, the next start retries it without dropping data.
      _importLegacyFiles();
    }
    if (current < schemaVersion) {
      _db.execute('PRAGMA user_version = $schemaVersion');
    }
  }

  /// Schema version 2 adds per-message delivery and read receipt state.
  /// Columns are added only when missing, so a retried upgrade is safe.
  void _migrateToV2() {
    final Set<String> columns = {
      for (final Row row in _db.select('PRAGMA table_info(messages)'))
        row['name'] as String,
    };
    _db.execute('BEGIN IMMEDIATE');
    try {
      if (!columns.contains('delivered_to')) {
        _db.execute('ALTER TABLE messages ADD COLUMN delivered_to TEXT');
      }
      if (!columns.contains('read_by')) {
        _db.execute('ALTER TABLE messages ADD COLUMN read_by TEXT');
      }
      if (!columns.contains('recipients')) {
        _db.execute('ALTER TABLE messages ADD COLUMN recipients TEXT');
      }
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Schema version 3 adds the author signature used to authenticate
  /// messages relayed through other ecosystem members.
  void _migrateToV3() {
    final Set<String> columns = {
      for (final Row row in _db.select('PRAGMA table_info(messages)'))
        row['name'] as String,
    };
    _db.execute('BEGIN IMMEDIATE');
    try {
      if (!columns.contains('origin_sig')) {
        _db.execute('ALTER TABLE messages ADD COLUMN origin_sig TEXT');
      }
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _createSchemaV1() {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS ecosystems (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        created_by TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        revision INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS ecosystem_members (
        ecosystem_id TEXT NOT NULL REFERENCES ecosystems(id) ON DELETE CASCADE,
        device_id TEXT NOT NULL,
        name TEXT NOT NULL,
        platform TEXT NOT NULL,
        joined_at INTEGER NOT NULL,
        PRIMARY KEY (ecosystem_id, device_id)
      );
      CREATE TABLE IF NOT EXISTS invitations (
        id TEXT PRIMARY KEY,
        ecosystem_id TEXT NOT NULL,
        ecosystem_name TEXT NOT NULL,
        from_device_id TEXT NOT NULL,
        from_device_name TEXT NOT NULL,
        to_device_id TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        expires_at INTEGER NOT NULL,
        members_json TEXT NOT NULL,
        revision INTEGER NOT NULL,
        ecosystem_created_at INTEGER,
        created_by TEXT,
        direction TEXT NOT NULL,
        status TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS messages (
        message_id TEXT PRIMARY KEY,
        ecosystem_id TEXT NOT NULL REFERENCES ecosystems(id) ON DELETE CASCADE,
        sender_id TEXT NOT NULL,
        sender_name TEXT NOT NULL,
        seq INTEGER NOT NULL,
        kind TEXT NOT NULL,
        body TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        protocol_version INTEGER NOT NULL,
        status TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_messages_chat
        ON messages(ecosystem_id, created_at, message_id);
      CREATE INDEX IF NOT EXISTS idx_messages_seq
        ON messages(ecosystem_id, sender_id, seq);
      CREATE TABLE IF NOT EXISTS sync_cursors (
        ecosystem_id TEXT NOT NULL REFERENCES ecosystems(id) ON DELETE CASCADE,
        device_id TEXT NOT NULL,
        last_seq INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (ecosystem_id, device_id)
      );
      CREATE TABLE IF NOT EXISTS known_devices (
        device_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        platform TEXT NOT NULL,
        os_version TEXT NOT NULL,
        public_key TEXT,
        last_seen INTEGER NOT NULL,
        last_address TEXT,
        last_port INTEGER
      );
      CREATE TABLE IF NOT EXISTS meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');
  }

  /// One-time import from the previous JSON/JSONL storage format.
  void _importLegacyFiles() {
    final List<Ecosystem> ecosystems = [];
    final List<Invitation> invitations = [];
    final Map<String, Object?> settings = {};

    final File stateFile = File('${directory.path}/state.json');
    if (stateFile.existsSync()) {
      try {
        final Object? decoded = jsonDecode(stateFile.readAsStringSync());
        if (decoded is Map) {
          final Map<String, Object?> data = Map<String, Object?>.from(decoded);
          final Object? rawEcosystems = data['ecosystems'];
          if (rawEcosystems is List) {
            for (final Object? item in rawEcosystems) {
              if (item is Map) {
                ecosystems.add(
                  Ecosystem.fromJson(Map<String, Object?>.from(item)),
                );
              }
            }
          }
          final Object? rawInvitations = data['invitations'];
          if (rawInvitations is List) {
            for (final Object? item in rawInvitations) {
              if (item is Map) {
                invitations.add(
                  Invitation.fromJson(Map<String, Object?>.from(item)),
                );
              }
            }
          }
          final Object? rawSettings = data['settings'];
          if (rawSettings is Map) {
            settings.addAll(Map<String, Object?>.from(rawSettings));
          }
        }
      } on Object {
        // A damaged legacy file is skipped; it is never deleted.
      }
    }

    if (ecosystems.isNotEmpty ||
        invitations.isNotEmpty ||
        settings.isNotEmpty) {
      _writeStateSync(
        ecosystems: ecosystems,
        invitations: invitations,
        settings: settings,
      );
    }

    final Directory messagesDir = Directory('${directory.path}/messages');
    if (!messagesDir.existsSync()) return;
    final Set<String> knownEcosystems = {
      for (final Ecosystem ecosystem in ecosystems) ecosystem.id,
    };
    final Map<String, Map<String, int>> senderCounters = {};
    for (final FileSystemEntity entity in messagesDir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.jsonl')) continue;
      List<String> lines;
      try {
        lines = entity.readAsLinesSync();
      } on Object {
        continue;
      }
      for (final String line in lines) {
        if (line.isEmpty) continue;
        try {
          final Object? decoded = jsonDecode(line);
          if (decoded is! Map) continue;
          final ChatMessage message = ChatMessage.fromJson(
            Map<String, Object?>.from(decoded),
          );
          if (!knownEcosystems.contains(message.ecosystemId)) continue;
          final Map<String, int> counters = senderCounters.putIfAbsent(
            message.ecosystemId,
            () => <String, int>{},
          );
          int counter = counters[message.senderId] ?? 0;
          final int seq = message.seq > 0 ? message.seq : counter + 1;
          if (seq > counter) counter = seq;
          counters[message.senderId] = counter;
          final ChatMessage normalized = ChatMessage(
            id: message.id,
            ecosystemId: message.ecosystemId,
            senderId: message.senderId,
            senderName: message.senderName,
            createdAt: message.createdAt,
            body: message.body,
            kind: message.kind,
            status: message.status,
            seq: seq,
            protocolVersion: message.protocolVersion,
          );
          _insertMessageSync(normalized);
        } on Object {
          continue;
        }
      }
    }
    _db.execute(
      "INSERT OR REPLACE INTO meta(key, value) VALUES ('legacy_import', '1')",
    );
  }

  // ------------------------------------------------------------------ state

  @override
  Future<PersistedState> loadState() async {
    final List<Ecosystem> ecosystems = [];
    final ResultSet ecosystemRows = _db.select(
      'SELECT id, name, created_by, created_at, revision '
      'FROM ecosystems ORDER BY created_at ASC',
    );
    for (final Row row in ecosystemRows) {
      final String id = row['id'] as String;
      final List<EcosystemMember> members = [];
      final ResultSet memberRows = _db.select(
        'SELECT device_id, name, platform, joined_at FROM ecosystem_members '
        'WHERE ecosystem_id = ? ORDER BY joined_at ASC, device_id ASC',
        [id],
      );
      for (final Row member in memberRows) {
        members.add(
          EcosystemMember(
            deviceId: member['device_id'] as String,
            name: member['name'] as String,
            platform: AppPlatformInfo.fromStorageKey(
              member['platform'] as String?,
            ),
            joinedAt: DateTime.fromMillisecondsSinceEpoch(
              member['joined_at'] as int,
            ),
          ),
        );
      }
      ecosystems.add(
        Ecosystem(
          id: id,
          name: row['name'] as String,
          createdBy: row['created_by'] as String,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
          ),
          revision: row['revision'] as int,
          members: List<EcosystemMember>.unmodifiable(members),
        ),
      );
    }

    final List<Invitation> invitations = [];
    for (final Row row in _db.select(
      'SELECT * FROM invitations ORDER BY created_at ASC',
    )) {
      try {
        final Object? members = jsonDecode(row['members_json'] as String);
        invitations.add(
          Invitation(
            id: row['id'] as String,
            ecosystemId: row['ecosystem_id'] as String,
            ecosystemName: row['ecosystem_name'] as String,
            fromDeviceId: row['from_device_id'] as String,
            fromDeviceName: row['from_device_name'] as String,
            toDeviceId: row['to_device_id'] as String,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              row['created_at'] as int,
            ),
            expiresAt: DateTime.fromMillisecondsSinceEpoch(
              row['expires_at'] as int,
            ),
            members: List<EcosystemMember>.unmodifiable([
              if (members is List)
                for (final Object? item in members)
                  if (item is Map)
                    EcosystemMember.fromJson(Map<String, Object?>.from(item)),
            ]),
            revision: row['revision'] as int,
            ecosystemCreatedAt: switch (row['ecosystem_created_at']) {
              final int value => DateTime.fromMillisecondsSinceEpoch(value),
              _ => null,
            },
            createdBy: row['created_by'] as String?,
            direction: row['direction'] == InvitationDirection.outgoing.name
                ? InvitationDirection.outgoing
                : InvitationDirection.incoming,
            status: InvitationStatus.values.firstWhere(
              (InvitationStatus value) => value.name == row['status'],
              orElse: () => InvitationStatus.pending,
            ),
          ),
        );
      } on Object {
        continue;
      }
    }

    final Map<String, Object?> settings = {};
    for (final Row row in _db.select('SELECT key, value FROM settings')) {
      try {
        settings[row['key'] as String] = jsonDecode(row['value'] as String);
      } on Object {
        // Ignore a damaged setting and keep the default.
      }
    }

    return PersistedState(
      ecosystems: ecosystems,
      invitations: invitations,
      settings: settings,
    );
  }

  @override
  Future<void> saveState({
    required Iterable<Ecosystem> ecosystems,
    required Iterable<Invitation> invitations,
    required Map<String, Object?> settings,
  }) async {
    _writeStateSync(
      ecosystems: ecosystems.toList(),
      invitations: invitations.toList(),
      settings: settings,
    );
  }

  void _writeStateSync({
    required List<Ecosystem> ecosystems,
    required List<Invitation> invitations,
    required Map<String, Object?> settings,
  }) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      // Remove ecosystems that no longer exist locally. Foreign keys cascade
      // to members, messages and sync cursors.
      if (ecosystems.isEmpty) {
        _db.execute('DELETE FROM ecosystems');
      } else {
        final String placeholders = List<String>.filled(
          ecosystems.length,
          '?',
        ).join(',');
        _db.execute('DELETE FROM ecosystems WHERE id NOT IN ($placeholders)', [
          for (final Ecosystem ecosystem in ecosystems) ecosystem.id,
        ]);
      }

      for (final Ecosystem ecosystem in ecosystems) {
        _db.execute(
          'INSERT INTO ecosystems(id, name, created_by, created_at, revision) '
          'VALUES (?, ?, ?, ?, ?) '
          'ON CONFLICT(id) DO UPDATE SET name = excluded.name, '
          'created_by = excluded.created_by, created_at = excluded.created_at, '
          'revision = excluded.revision',
          [
            ecosystem.id,
            ecosystem.name,
            ecosystem.createdBy,
            ecosystem.createdAt.millisecondsSinceEpoch,
            ecosystem.revision,
          ],
        );
        _db.execute('DELETE FROM ecosystem_members WHERE ecosystem_id = ?', [
          ecosystem.id,
        ]);
        for (final EcosystemMember member in ecosystem.members) {
          _db.execute(
            'INSERT INTO ecosystem_members '
            '(ecosystem_id, device_id, name, platform, joined_at) '
            'VALUES (?, ?, ?, ?, ?)',
            [
              ecosystem.id,
              member.deviceId,
              member.name,
              member.platform.storageKey,
              member.joinedAt.millisecondsSinceEpoch,
            ],
          );
        }
      }

      _db.execute('DELETE FROM invitations');
      for (final Invitation invitation in invitations) {
        _db.execute(
          'INSERT INTO invitations '
          '(id, ecosystem_id, ecosystem_name, from_device_id, '
          'from_device_name, to_device_id, created_at, expires_at, '
          'members_json, revision, ecosystem_created_at, created_by, '
          'direction, status) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            invitation.id,
            invitation.ecosystemId,
            invitation.ecosystemName,
            invitation.fromDeviceId,
            invitation.fromDeviceName,
            invitation.toDeviceId,
            invitation.createdAt.millisecondsSinceEpoch,
            invitation.expiresAt.millisecondsSinceEpoch,
            jsonEncode([
              for (final EcosystemMember member in invitation.members)
                member.toJson(),
            ]),
            invitation.revision,
            invitation.ecosystemCreatedAt?.millisecondsSinceEpoch,
            invitation.createdBy,
            invitation.direction.name,
            invitation.status.name,
          ],
        );
      }

      _db.execute('DELETE FROM settings');
      for (final MapEntry<String, Object?> entry in settings.entries) {
        _db.execute('INSERT INTO settings(key, value) VALUES (?, ?)', [
          entry.key,
          jsonEncode(entry.value),
        ]);
      }
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // --------------------------------------------------------------- messages

  @override
  Future<void> appendMessage(ChatMessage message) async {
    _insertMessageSync(message);
    await _touchCursor(message.ecosystemId, message.senderId, message.seq);
  }

  void _insertMessageSync(ChatMessage message) {
    _db.execute(
      'INSERT OR IGNORE INTO messages '
      '(message_id, ecosystem_id, sender_id, sender_name, seq, kind, body, '
      'created_at, protocol_version, status, delivered_to, read_by, '
      'recipients, origin_sig) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        message.id,
        message.ecosystemId,
        message.senderId,
        message.senderName,
        message.seq,
        message.kind.name,
        // File metadata is stored as JSON in the existing body column, so the
        // schema stays compatible with databases from earlier releases.
        message.attachment != null
            ? jsonEncode(message.attachment!.toJson())
            : message.body,
        message.createdAt.millisecondsSinceEpoch,
        message.protocolVersion,
        message.status.name,
        jsonEncode(message.deliveredTo.toList()),
        jsonEncode(message.readBy.toList()),
        jsonEncode(message.recipients),
        message.originSig,
      ],
    );
  }

  @override
  Future<bool> containsMessage(String ecosystemId, String messageId) async {
    final ResultSet rows = _db.select(
      'SELECT 1 FROM messages WHERE ecosystem_id = ? AND message_id = ? '
      'LIMIT 1',
      [ecosystemId, messageId],
    );
    return rows.isNotEmpty;
  }

  @override
  Future<ChatMessage?> loadMessage(
    String ecosystemId,
    String messageId, {
    required String mineDeviceId,
  }) async {
    final ResultSet rows = _db.select(
      'SELECT * FROM messages WHERE ecosystem_id = ? AND message_id = ? '
      'LIMIT 1',
      [ecosystemId, messageId],
    );
    if (rows.isEmpty) return null;
    return _messageFromRow(rows.single, mineDeviceId);
  }

  @override
  Future<List<ChatMessage>> loadUnreadIncoming(
    String ecosystemId,
    String localDeviceId,
  ) async {
    final List<ChatMessage> unread = [];
    for (final Row row in _db.select(
      'SELECT * FROM messages WHERE ecosystem_id = ? AND sender_id != ? '
      'ORDER BY created_at ASC, message_id ASC',
      [ecosystemId, localDeviceId],
    )) {
      final List<String> readBy = _stringList(row['read_by']);
      if (readBy.contains(localDeviceId)) continue;
      unread.add(_messageFromRow(row, localDeviceId));
    }
    return unread;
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
    _db.execute(
      'UPDATE messages SET status = ? WHERE ecosystem_id = ? '
      'AND message_id = ?',
      [status.name, ecosystemId, messageId],
    );
  }

  @override
  Future<void> updateMessageState(
    String ecosystemId,
    String messageId, {
    required MessageStatus status,
    required List<String> deliveredTo,
    required List<String> readBy,
  }) async {
    _db.execute(
      'UPDATE messages SET status = ?, delivered_to = ?, read_by = ? '
      'WHERE ecosystem_id = ? AND message_id = ?',
      [
        status.name,
        jsonEncode(deliveredTo),
        jsonEncode(readBy),
        ecosystemId,
        messageId,
      ],
    );
  }

  @override
  Future<List<LocalReadReceipt>> loadLocalReadReceipts(
    String ecosystemId,
    String localDeviceId,
  ) async {
    final List<LocalReadReceipt> receipts = [];
    for (final Row row in _db.select(
      'SELECT message_id, sender_id, read_by FROM messages '
      'WHERE ecosystem_id = ? AND sender_id != ?',
      [ecosystemId, localDeviceId],
    )) {
      final List<String> readBy = _stringList(row['read_by']);
      if (!readBy.contains(localDeviceId)) continue;
      receipts.add(
        LocalReadReceipt(
          messageId: row['message_id'] as String,
          senderId: row['sender_id'] as String,
        ),
      );
    }
    return receipts;
  }

  static String _rowString(Row row, String column) {
    try {
      final Object? value = row[column];
      return value is String ? value : '';
    } on Object {
      return '';
    }
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final Object? item in decoded)
          if (item is String && item.isNotEmpty) item,
      ];
    } on Object {
      return const [];
    }
  }

  /// Newest [limit] messages, oldest first.
  @override
  Future<List<ChatMessage>> loadLatest(
    String ecosystemId, {
    required String mineDeviceId,
    int limit = 60,
  }) async {
    final List<ChatMessage> messages = [
      for (final Row row in _db.select(
        'SELECT * FROM messages WHERE ecosystem_id = ? '
        'ORDER BY created_at DESC, message_id DESC LIMIT ?',
        [ecosystemId, limit],
      ))
        _messageFromRow(row, mineDeviceId),
    ];
    return messages.reversed.toList();
  }

  /// Up to [limit] messages older than [oldestId], oldest first.
  @override
  Future<List<ChatMessage>> loadOlder(
    String ecosystemId, {
    required String mineDeviceId,
    required String oldestId,
    int limit = 60,
  }) async {
    final ResultSet anchorRows = _db.select(
      'SELECT created_at, message_id FROM messages '
      'WHERE ecosystem_id = ? AND message_id = ? LIMIT 1',
      [ecosystemId, oldestId],
    );
    if (anchorRows.isEmpty) return const [];
    final Row anchor = anchorRows.single;
    final List<ChatMessage> older = [
      for (final Row row in _db.select(
        'SELECT * FROM messages WHERE ecosystem_id = ? AND '
        '(created_at < ? OR (created_at = ? AND message_id < ?)) '
        'ORDER BY created_at DESC, message_id DESC LIMIT ?',
        [
          ecosystemId,
          anchor['created_at'],
          anchor['created_at'],
          oldestId,
          limit,
        ],
      ))
        _messageFromRow(row, mineDeviceId),
    ];
    return older.reversed.toList();
  }

  @override
  Future<List<MessageMeta>> loadMessageIndex(String ecosystemId) async {
    return [
      for (final Row row in _db.select(
        'SELECT message_id, sender_id, seq FROM messages '
        'WHERE ecosystem_id = ? ORDER BY created_at ASC, message_id ASC',
        [ecosystemId],
      ))
        MessageMeta(
          id: row['message_id'] as String,
          senderId: row['sender_id'] as String,
          seq: row['seq'] as int,
        ),
    ];
  }

  /// Highest stored sequence number per sender for one ecosystem.
  @override
  Future<Map<String, int>> maxSequences(String ecosystemId) async {
    final Map<String, int> result = {};
    for (final Row row in _db.select(
      'SELECT sender_id, MAX(seq) AS max_seq FROM messages '
      'WHERE ecosystem_id = ? GROUP BY sender_id',
      [ecosystemId],
    )) {
      result[row['sender_id'] as String] = row['max_seq'] as int;
    }
    return result;
  }

  /// Messages from [senderId] with a sequence number above [afterSeq].
  @override
  Future<List<ChatMessage>> messagesAfter(
    String ecosystemId,
    String senderId,
    int afterSeq, {
    required String mineDeviceId,
    int limit = 200,
  }) async {
    return [
      for (final Row row in _db.select(
        'SELECT * FROM messages WHERE ecosystem_id = ? AND sender_id = ? '
        'AND seq > ? ORDER BY seq ASC LIMIT ?',
        [ecosystemId, senderId, afterSeq, limit],
      ))
        _messageFromRow(row, mineDeviceId),
    ];
  }

  @override
  Future<void> deleteMessages(String ecosystemId) async {
    _db.execute('DELETE FROM messages WHERE ecosystem_id = ?', [ecosystemId]);
    _db.execute('DELETE FROM sync_cursors WHERE ecosystem_id = ?', [
      ecosystemId,
    ]);
  }

  @override
  Future<void> removeEcosystemAtomically(String ecosystemId) async {
    _db.execute('BEGIN IMMEDIATE');
    try {
      _db.execute('DELETE FROM messages WHERE ecosystem_id = ?', [ecosystemId]);
      _db.execute('DELETE FROM sync_cursors WHERE ecosystem_id = ?', [
        ecosystemId,
      ]);
      _db.execute('DELETE FROM invitations WHERE ecosystem_id = ?', [
        ecosystemId,
      ]);
      _db.execute('DELETE FROM ecosystem_members WHERE ecosystem_id = ?', [
        ecosystemId,
      ]);
      _db.execute('DELETE FROM ecosystems WHERE id = ?', [ecosystemId]);
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<Map<String, int>> loadSyncCursors(String ecosystemId) async {
    final Map<String, int> cursors = {};
    for (final Row row in _db.select(
      'SELECT device_id, last_seq FROM sync_cursors WHERE ecosystem_id = ?',
      [ecosystemId],
    )) {
      cursors[row['device_id'] as String] = row['last_seq'] as int;
    }
    return cursors;
  }

  Future<void> _touchCursor(
    String ecosystemId,
    String deviceId,
    int seq,
  ) async {
    if (seq <= 0) return;
    _db.execute(
      'INSERT INTO sync_cursors(ecosystem_id, device_id, last_seq, updated_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(ecosystem_id, device_id) DO UPDATE SET '
      'last_seq = MAX(last_seq, excluded.last_seq), '
      'updated_at = excluded.updated_at',
      [ecosystemId, deviceId, seq, DateTime.now().millisecondsSinceEpoch],
    );
  }

  ChatMessage _messageFromRow(Row row, String mineDeviceId) {
    final String rawKind = row['kind'] as String;
    final String storedBody = row['body'] as String;
    FileAttachment? attachment;
    if (rawKind == MessageKind.file.name) {
      try {
        attachment = FileAttachment.tryParse(jsonDecode(storedBody));
      } on Object {
        attachment = null;
      }
    }
    final bool isFile = attachment != null;
    return ChatMessage(
      id: row['message_id'] as String,
      ecosystemId: row['ecosystem_id'] as String,
      senderId: row['sender_id'] as String,
      senderName: row['sender_name'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      body: isFile ? attachment.name : storedBody,
      kind: isFile ? MessageKind.file : MessageKind.text,
      attachment: isFile ? attachment : null,
      status: MessageStatus.values.firstWhere(
        (MessageStatus value) => value.name == row['status'],
        orElse: () => MessageStatus.sent,
      ),
      mine: row['sender_id'] == mineDeviceId,
      seq: row['seq'] as int,
      protocolVersion: row['protocol_version'] as int,
      recipients: _stringList(row['recipients']),
      deliveredTo: _stringList(row['delivered_to']).toSet(),
      readBy: _stringList(row['read_by']).toSet(),
      originSig: _rowString(row, 'origin_sig'),
    );
  }

  // ---------------------------------------------------------- known devices

  @override
  Future<void> upsertKnownDevice(EcosystemDevice device) async {
    if (device.isSelf) return;
    _db.execute(
      'INSERT INTO known_devices '
      '(device_id, name, platform, os_version, public_key, last_seen, '
      'last_address, last_port) VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(device_id) DO UPDATE SET name = excluded.name, '
      'platform = excluded.platform, os_version = excluded.os_version, '
      'public_key = COALESCE(excluded.public_key, public_key), '
      'last_seen = excluded.last_seen, '
      'last_address = COALESCE(excluded.last_address, last_address), '
      'last_port = COALESCE(excluded.last_port, last_port)',
      [
        device.id,
        device.name,
        device.platform.storageKey,
        device.osVersion,
        device.publicKeyBase64,
        device.lastSeen.millisecondsSinceEpoch,
        device.ipAddress,
        device.port,
      ],
    );
  }

  @override
  Future<void> removeKnownDevice(String deviceId) async {
    _db.execute('DELETE FROM known_devices WHERE device_id = ?', [deviceId]);
  }

  @override
  Future<List<EcosystemDevice>> loadKnownDevices() async {
    return [
      for (final Row row in _db.select(
        'SELECT * FROM known_devices ORDER BY last_seen DESC',
      ))
        EcosystemDevice(
          id: row['device_id'] as String,
          name: row['name'] as String,
          platform: AppPlatformInfo.fromStorageKey(row['platform'] as String?),
          osVersion: (row['os_version'] as String?) ?? '',
          lastSeen: DateTime.fromMillisecondsSinceEpoch(
            row['last_seen'] as int,
          ),
          ipAddress: row['last_address'] as String?,
          port: row['last_port'] as int?,
          publicKeyBase64: row['public_key'] as String?,
        ),
    ];
  }

  @override
  Future<void> pruneKnownDevices({int olderThanDays = 7}) async {
    final DateTime cutoff = DateTime.now().subtract(
      Duration(days: olderThanDays),
    );
    _db.execute(
      'DELETE FROM known_devices WHERE last_seen < ? AND device_id NOT IN '
      '(SELECT device_id FROM ecosystem_members)',
      [cutoff.millisecondsSinceEpoch],
    );
  }
}
