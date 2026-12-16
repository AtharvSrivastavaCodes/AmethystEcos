import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/platform/app_platform.dart';
import '../data/identity/local_identity.dart';
import '../data/models/chat_message.dart';
import '../data/models/ecosystem.dart';
import '../data/models/ecosystem_device.dart';
import '../data/models/invitation.dart';
import '../data/net/lan_mesh.dart';
import '../data/net/protocol.dart';
import '../data/store/app_repository.dart';

/// Builds the mesh for a given identity, so tests can disable discovery.
typedef MeshBuilder = LanMesh Function(LocalIdentity identity);

/// Single source of truth for ecosystems, invitations, presence and chat.
///
/// Widgets only talk to this controller. Networking, persistence and
/// cryptography stay below it in `lib/data/`.
class EcosystemController extends ChangeNotifier {
  EcosystemController({
    this.storageDirectory,
    this.meshBuilder,
    this.enableMesh = true,
  });

  final Directory? storageDirectory;
  final MeshBuilder? meshBuilder;
  final bool enableMesh;

  AppRepository? _repository;
  MessageLog? _logs;
  LanMesh? _mesh;
  StreamSubscription<MeshEvent>? _meshSubscription;
  LocalIdentity? _identity;

  final Map<String, Ecosystem> _ecosystems = {};
  final List<Invitation> _invitations = [];
  final Map<String, EcosystemDevice> _peers = {};
  final Map<String, List<ChatMessage>> _messages = {};
  final Map<String, int> _unread = {};
  final Map<String, bool> _historyComplete = {};
  final Set<String> _seenMessageIds = {};
  final Set<String> _visibleTables = {};

  bool _ready = false;
  bool _initializing = false;
  bool _scanning = false;
  String? _error;
  String? _notice;
  bool _autoScan = true;
  bool _motionEnabled = true;
  bool _notificationsEnabled = false;
  Timer? _invitationTimer;
  Future<void> _saveChain = Future<void>.value();

  // ---------------------------------------------------------------- getters

  bool get ready => _ready;
  bool get initializing => _initializing;
  String? get error => _error;
  String? get notice => _notice;
  bool get isScanning => _scanning;
  bool get autoScan => _autoScan;
  bool get motionEnabled => _motionEnabled;
  bool get notificationsEnabled => _notificationsEnabled;

  String get deviceName => _identity?.name ?? 'This device';
  AppPlatform get devicePlatform => _identity?.platform ?? AppPlatform.unknown;
  String get deviceId => _identity?.deviceId ?? '';
  int? get listenPort => _mesh?.port;
  LocalIdentity? get identity => _identity;

  EcosystemDevice get selfDevice {
    final LocalIdentity? identity = _identity;
    return EcosystemDevice(
      id: identity?.deviceId ?? 'self',
      name: identity?.name ?? 'This device',
      platform: identity?.platform ?? AppPlatform.unknown,
      osVersion: identity?.osVersion ?? '',
      lastSeen: DateTime.now(),
      isSelf: true,
    );
  }

  /// This device first, then discovered devices by name.
  List<EcosystemDevice> get devices {
    final List<EcosystemDevice> others = _peers.values.toList()
      ..sort(
        (EcosystemDevice a, EcosystemDevice b) => a.name.compareTo(b.name),
      );
    return [selfDevice, ...others];
  }

  List<EcosystemDevice> get onlineDevices =>
      devices.where((EcosystemDevice device) => device.isOnline).toList();

  EcosystemDevice? deviceFor(String id) {
    if (id == _identity?.deviceId) return selfDevice;
    return _peers[id];
  }

  int get onlineCount => onlineDevices.length;

  List<Ecosystem> get ecosystems {
    final List<Ecosystem> list = _ecosystems.values.toList()
      ..sort((Ecosystem a, Ecosystem b) => b.createdAt.compareTo(a.createdAt));
    return List<Ecosystem>.unmodifiable(list);
  }

  Ecosystem? ecosystemById(String id) => _ecosystems[id];

  List<Invitation> get incomingInvitations =>
      _invitations.where((Invitation i) => i.isIncoming && i.isPending).toList()
        ..sort(
          (Invitation a, Invitation b) => b.createdAt.compareTo(a.createdAt),
        );

  List<Invitation> get outgoingInvitations =>
      _invitations
          .where((Invitation i) => !i.isIncoming && i.isPending)
          .toList()
        ..sort(
          (Invitation a, Invitation b) => b.createdAt.compareTo(a.createdAt),
        );

  int get pendingInvitationCount => incomingInvitations.length;

  List<ChatMessage> messagesFor(String ecosystemId) =>
      List<ChatMessage>.unmodifiable(_messages[ecosystemId] ?? const []);

  bool historyLoaded(String ecosystemId) => _messages.containsKey(ecosystemId);
  bool historyComplete(String ecosystemId) =>
      _historyComplete[ecosystemId] ?? false;
  int unreadFor(String ecosystemId) => _unread[ecosystemId] ?? 0;

  bool isConnected(String deviceId) => _mesh?.isConnected(deviceId) ?? false;

  // ------------------------------------------------------------ lifecycle

  Future<void> initialize() async {
    if (_initializing || _ready) return;
    _initializing = true;
    notifyListeners();
    try {
      final AppRepository repository = storageDirectory == null
          ? await AppRepository.open()
          : AppRepository(storageDirectory!);
      _repository = repository;
      _logs = MessageLog(repository.directory);

      final LocalIdentity identity = await IdentityService.loadOrCreate(
        repository.identityFile,
      );
      _identity = identity;

      final PersistedState state = await repository.loadState();
      for (final Ecosystem ecosystem in state.ecosystems) {
        _ecosystems[ecosystem.id] = ecosystem;
      }
      _invitations.addAll(state.invitations);
      _autoScan = state.settings['autoScan'] as bool? ?? true;
      _motionEnabled = state.settings['motion'] as bool? ?? true;
      _notificationsEnabled = state.settings['notifications'] as bool? ?? false;

      _pruneExpiredInvitations(notify: false);

      if (enableMesh) {
        final LanMesh mesh =
            meshBuilder?.call(identity) ?? LanMesh(identity: identity);
        _mesh = mesh;
        _meshSubscription = mesh.events.listen(_onMeshEvent);
        try {
          await mesh.start();
        } on Object catch (error) {
          _notice = 'Local network unavailable: $error';
        }
      }

      _invitationTimer = Timer.periodic(
        const Duration(seconds: 45),
        (_) => _pruneExpiredInvitations(),
      );
      _ready = true;
    } on Object catch (error) {
      _error = 'Could not start AmethystEcos: $error';
      _ready = true;
    } finally {
      _initializing = false;
      notifyListeners();
    }
  }

  Future<void> setActive(bool active) async {
    await _mesh?.setActive(active);
  }

  void clearNotice() {
    if (_notice == null) return;
    _notice = null;
    notifyListeners();
  }

  // -------------------------------------------------------------- presence

  Future<void> scan() async {
    if (!_ready) return;
    _mesh?.scan();
  }

  /// Scans when the user opens a screen that shows nearby devices, unless
  /// they turned "Scan on open" off in Settings.
  void scanOnOpen() {
    if (!_autoScan) return;
    _mesh?.scan();
  }

  Future<void> stopScan() async {
    _mesh?.stopScan();
  }

  void _onMeshEvent(MeshEvent event) {
    switch (event) {
      case MeshPeerSeen(:final DiscoveredPeer peer):
        final EcosystemDevice device = peer.toDevice();
        final EcosystemDevice? previous = _peers[peer.id];
        final DeviceStatus? previousStatus = previous?.status;
        _peers[peer.id] = device;
        // Beacons repeat every few seconds. Only rebuild when the peer is new
        // or something visible changed, not on every presence refresh.
        final bool changed =
            previous == null ||
            previous.name != device.name ||
            previous.platform != device.platform ||
            previous.osVersion != device.osVersion ||
            previous.ipAddress != device.ipAddress ||
            previous.port != device.port ||
            previousStatus != device.status;
        if (changed) notifyListeners();
      case MeshPeerLost(:final String deviceId):
        // Keep the device in the list so it can show as idle or offline and
        // still receive invitations when it returns. Drop only very old ones.
        final EcosystemDevice? device = _peers[deviceId];
        if (device == null) return;
        if (DateTime.now().difference(device.lastSeen).inDays > 7) {
          _peers.remove(deviceId);
        }
        notifyListeners();
      case MeshPeerConnected(:final EcosystemDevice device):
        _peers[device.id] = device.copyWith(lastSeen: DateTime.now());
        unawaited(_syncWithPeer(device.id));
        notifyListeners();
      case MeshPeerDisconnected():
        notifyListeners();
      case MeshScanChanged(:final bool scanning):
        if (_scanning == scanning) return;
        _scanning = scanning;
        notifyListeners();
      case MeshNotice(:final String message):
        _notice = message;
        notifyListeners();
      case MeshFrame(:final String deviceId, :final IncomingFrame frame):
        _notice = null;
        unawaited(_handleFrame(deviceId, frame));
    }
  }

  // ------------------------------------------------------------- ecosystems

  Future<Ecosystem?> createEcosystem({
    required String name,
    required List<String> deviceIds,
  }) async {
    final String trimmed = name.trim();
    if (trimmed.isEmpty) return null;

    final DateTime now = DateTime.now();
    // Invited devices become members only after they accept.
    final List<EcosystemMember> members = [_selfMember(now)];
    final List<String> targets = [
      for (final String id in deviceIds.toSet())
        if (id != deviceId && _peers.containsKey(id)) id,
    ];

    final Ecosystem ecosystem = Ecosystem(
      id: 'eco_${Wire.randomNonce(10)}',
      name: trimmed,
      createdAt: now,
      createdBy: deviceId,
      revision: 1,
      members: List<EcosystemMember>.unmodifiable(members),
    );
    _ecosystems[ecosystem.id] = ecosystem;

    for (final String target in targets) {
      final Invitation invitation = _newInvitation(ecosystem, target, now);
      _invitations.add(invitation);
      await _mesh?.send(target, 'invite', _invitationBody(invitation));
    }

    _persist();
    notifyListeners();
    return ecosystem;
  }

  Future<void> renameEcosystem(String ecosystemId, String name) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    final String trimmed = name.trim();
    if (ecosystem == null || trimmed.isEmpty || trimmed == ecosystem.name) {
      return;
    }
    if (ecosystem.createdBy != deviceId) return;

    final Ecosystem updated = ecosystem.copyWith(
      name: trimmed,
      revision: ecosystem.revision + 1,
    );
    _ecosystems[ecosystemId] = updated;
    _persist();
    notifyListeners();
    await _broadcastMembership(updated);
  }

  /// Adds another discovered device to an existing ecosystem.
  Future<bool> inviteDevice(String ecosystemId, String targetDeviceId) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(deviceId)) return false;
    if (ecosystem.contains(targetDeviceId) || targetDeviceId == deviceId) {
      return false;
    }
    final bool alreadyPending = _invitations.any(
      (Invitation i) =>
          !i.isIncoming &&
          i.ecosystemId == ecosystemId &&
          i.toDeviceId == targetDeviceId &&
          i.isPending,
    );
    if (alreadyPending) return false;

    final Invitation invitation = _newInvitation(
      ecosystem,
      targetDeviceId,
      DateTime.now(),
    );
    _invitations.add(invitation);
    _persist();
    notifyListeners();
    await _mesh?.send(targetDeviceId, 'invite', _invitationBody(invitation));
    return true;
  }

  Future<void> removeMember(String ecosystemId, String memberId) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || ecosystem.createdBy != deviceId) return;
    if (memberId == deviceId || !ecosystem.contains(memberId)) return;

    final List<EcosystemMember> members = ecosystem.members
        .where((EcosystemMember member) => member.deviceId != memberId)
        .toList();
    final Ecosystem updated = ecosystem.withMembership(
      List<EcosystemMember>.unmodifiable(members),
    );
    _ecosystems[ecosystemId] = updated;
    _persist();
    notifyListeners();

    await _mesh?.send(memberId, 'removed', {'ecosystemId': ecosystemId});
    await _broadcastMembership(updated);
  }

  Future<void> leaveEcosystem(String ecosystemId) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return;
    final List<String> others = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    await _mesh?.broadcast(others, 'leave', {'ecosystemId': ecosystemId});
    await _removeEcosystemLocal(ecosystemId);
  }

  Future<void> deleteEcosystem(String ecosystemId) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return;
    if (ecosystem.createdBy != deviceId) {
      await leaveEcosystem(ecosystemId);
      return;
    }
    final List<String> others = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    await _mesh?.broadcast(others, 'ecosystemDeleted', {
      'ecosystemId': ecosystemId,
    });
    await _removeEcosystemLocal(ecosystemId);
  }

  // ------------------------------------------------------------ invitations

  Future<void> acceptInvitation(String invitationId) async {
    final int index = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId,
    );
    if (index < 0) return;
    final Invitation invitation = _invitations[index];
    if (!invitation.isIncoming || !invitation.isPending) return;

    final DateTime now = DateTime.now();
    final List<EcosystemMember> members = [
      for (final EcosystemMember member in invitation.members)
        if (member.deviceId != deviceId) member,
      _selfMember(now),
    ];

    final Ecosystem ecosystem = Ecosystem(
      id: invitation.ecosystemId,
      name: invitation.ecosystemName,
      createdAt: invitation.ecosystemCreatedAt ?? invitation.createdAt,
      createdBy: invitation.createdBy ?? invitation.fromDeviceId,
      revision: invitation.revision,
      members: List<EcosystemMember>.unmodifiable(members),
    );
    _ecosystems[ecosystem.id] = ecosystem;
    // Kept as "accepted" until the inviter confirms with a membership frame,
    // so accepting while offline still reaches them on reconnect.
    _invitations[index] = invitation.copyWith(
      status: InvitationStatus.accepted,
    );
    _persist();
    notifyListeners();

    await _sendAcceptance(invitation);
  }

  Future<void> rejectInvitation(String invitationId) async {
    final int index = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId,
    );
    if (index < 0) return;
    final Invitation invitation = _invitations[index];
    if (!invitation.isIncoming) return;
    _invitations.removeAt(index);
    _persist();
    notifyListeners();
    await _mesh?.send(invitation.fromDeviceId, 'inviteReject', {
      'invitationId': invitation.id,
      'ecosystemId': invitation.ecosystemId,
    });
  }

  Future<void> cancelInvitation(String invitationId) async {
    final int index = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId,
    );
    if (index < 0) return;
    final Invitation invitation = _invitations[index];
    if (invitation.isIncoming) return;
    _invitations.removeAt(index);
    _persist();
    notifyListeners();
    await _mesh?.send(invitation.toDeviceId, 'inviteCancel', {
      'invitationId': invitation.id,
      'ecosystemId': invitation.ecosystemId,
    });
  }

  Future<void> _sendAcceptance(Invitation invitation) async {
    await _mesh?.send(invitation.fromDeviceId, 'inviteAccept', {
      'invitationId': invitation.id,
      'ecosystemId': invitation.ecosystemId,
      'member': _selfMember(DateTime.now()).toJson(),
    });
  }

  // --------------------------------------------------------- Amethyst Table

  /// Marks the table screen as visible so new messages do not count as unread.
  void setTableVisible(String ecosystemId, bool visible) {
    if (visible) {
      _visibleTables.add(ecosystemId);
      markRead(ecosystemId);
    } else {
      _visibleTables.remove(ecosystemId);
    }
  }

  Future<void> openTable(String ecosystemId) async {
    _unread[ecosystemId] = 0;
    if (_messages.containsKey(ecosystemId)) {
      notifyListeners();
      return;
    }
    final MessageLog? logs = _logs;
    if (logs == null) return;
    final List<ChatMessage> page = await logs.loadLatest(
      ecosystemId,
      mineDeviceId: deviceId,
    );
    // Copy: the log returns a fixed-length sublist, and messages are appended
    // here while the table is open.
    _messages[ecosystemId] = List<ChatMessage>.of(page);
    _seenMessageIds.addAll(page.map((ChatMessage m) => m.id));
    _historyComplete[ecosystemId] = page.length < 60;
    notifyListeners();
  }

  Future<void> loadOlder(String ecosystemId) async {
    final MessageLog? logs = _logs;
    final List<ChatMessage> current = _messages[ecosystemId] ?? const [];
    if (logs == null || current.isEmpty || historyComplete(ecosystemId)) return;
    final List<ChatMessage> older = await logs.loadOlder(
      ecosystemId,
      mineDeviceId: deviceId,
      oldestId: current.first.id,
    );
    _historyComplete[ecosystemId] = older.length < 60;
    if (older.isNotEmpty) {
      _messages[ecosystemId] = [...older, ...current];
      _seenMessageIds.addAll(older.map((ChatMessage m) => m.id));
    }
    notifyListeners();
  }

  void markRead(String ecosystemId) {
    if ((_unread[ecosystemId] ?? 0) == 0) return;
    _unread[ecosystemId] = 0;
    notifyListeners();
  }

  Future<void> sendMessage(String ecosystemId, String text) async {
    final String body = text.trim();
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (body.isEmpty || ecosystem == null || !ecosystem.contains(deviceId)) {
      return;
    }

    final ChatMessage message = ChatMessage(
      id: 'msg_${Wire.randomNonce(10)}',
      ecosystemId: ecosystemId,
      senderId: deviceId,
      senderName: deviceName,
      createdAt: DateTime.now(),
      body: body,
      status: MessageStatus.queued,
      mine: true,
    );

    await _logs?.append(message);
    _messages.putIfAbsent(ecosystemId, () => <ChatMessage>[]).add(message);
    _seenMessageIds.add(message.id);
    _unread[ecosystemId] = 0;
    notifyListeners();

    final List<String> recipients = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    final List<String> reached =
        await _mesh?.broadcast(recipients, 'msg', _messageBody(message)) ??
        const [];
    await _setStatus(
      ecosystemId,
      message.id,
      recipients.isEmpty || reached.isNotEmpty
          ? MessageStatus.sent
          : MessageStatus.queued,
    );
  }

  Future<void> _setStatus(
    String ecosystemId,
    String messageId,
    MessageStatus status,
  ) async {
    final List<ChatMessage>? messages = _messages[ecosystemId];
    if (messages == null) return;
    final int index = messages.indexWhere((ChatMessage m) => m.id == messageId);
    if (index < 0) return;
    if (messages[index].status == status) return;
    _messages[ecosystemId] = [
      ...messages.sublist(0, index),
      messages[index].copyWith(status: status),
      ...messages.sublist(index + 1),
    ];
    notifyListeners();
  }

  // ---------------------------------------------------------------- settings

  void setAutoScan(bool value) {
    if (_autoScan == value) return;
    _autoScan = value;
    _persist();
    notifyListeners();
  }

  void setMotionEnabled(bool value) {
    if (_motionEnabled == value) return;
    _motionEnabled = value;
    _persist();
    notifyListeners();
  }

  void setNotificationsEnabled(bool value) {
    if (_notificationsEnabled == value) return;
    _notificationsEnabled = value;
    _persist();
    notifyListeners();
  }

  // ----------------------------------------------------------- peer syncing

  Future<void> _syncWithPeer(String peerId) async {
    final LanMesh? mesh = _mesh;
    if (mesh == null) return;

    for (final Ecosystem ecosystem in _ecosystems.values) {
      if (ecosystem.contains(deviceId) && ecosystem.contains(peerId)) {
        await mesh.send(peerId, 'membership', ecosystem.toJson());
      }
    }

    for (final Invitation invitation in List<Invitation>.of(_invitations)) {
      if (invitation.isIncoming &&
          invitation.status == InvitationStatus.accepted &&
          invitation.fromDeviceId == peerId) {
        await _sendAcceptance(invitation);
      }
      if (!invitation.isIncoming &&
          invitation.isPending &&
          invitation.toDeviceId == peerId) {
        await mesh.send(peerId, 'invite', _invitationBody(invitation));
      }
    }

    await _retryQueuedMessages(peerId);
  }

  Future<void> _retryQueuedMessages(String peerId) async {
    final LanMesh? mesh = _mesh;
    final MessageLog? logs = _logs;
    if (mesh == null || logs == null) return;

    for (final Ecosystem ecosystem in _ecosystems.values) {
      if (!ecosystem.contains(peerId) || !ecosystem.contains(deviceId)) {
        continue;
      }
      List<ChatMessage> messages = _messages[ecosystem.id] ?? const [];
      if (messages.isEmpty) {
        messages = await logs.loadLatest(ecosystem.id, mineDeviceId: deviceId);
      }
      for (final ChatMessage message in messages) {
        if (!message.mine || message.status == MessageStatus.delivered) {
          continue;
        }
        await mesh.send(peerId, 'msg', _messageBody(message));
      }
    }
  }

  Future<void> _broadcastMembership(Ecosystem ecosystem) async {
    final List<String> recipients = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    await _mesh?.broadcast(recipients, 'membership', ecosystem.toJson());
  }

  // ----------------------------------------------------------- frame handling

  Future<void> _handleFrame(String fromDeviceId, IncomingFrame frame) async {
    if (fromDeviceId != frame.from) return;
    try {
      switch (frame.type) {
        case 'invite':
          await _onInvite(fromDeviceId, frame);
        case 'inviteAccept':
          await _onInviteAccept(fromDeviceId, frame);
        case 'inviteReject':
          await _onInviteReject(fromDeviceId, frame);
        case 'inviteCancel':
          await _onInviteCancel(fromDeviceId, frame);
        case 'membership':
          await _onMembership(fromDeviceId, frame);
        case 'removed':
          await _onRemoved(fromDeviceId, frame);
        case 'leave':
          await _onLeave(fromDeviceId, frame);
        case 'ecosystemDeleted':
          await _onEcosystemDeleted(fromDeviceId, frame);
        case 'msg':
          await _onMessage(fromDeviceId, frame);
        case 'ack':
          await _onAck(fromDeviceId, frame);
        default:
          return;
      }
    } on Object catch (error) {
      _notice = 'Ignored a malformed update: $error';
      notifyListeners();
    }
  }

  Future<void> _onInvite(String fromDeviceId, IncomingFrame frame) async {
    final String? invitationId = frame.string('invitationId');
    final String? ecosystemId = frame.string('ecosystemId');
    final String? name = frame.string('name');
    final int? createdAt = frame.integer('createdAt');
    final int? expiresAt = frame.integer('expiresAt');
    if (invitationId == null || ecosystemId == null || name == null) return;
    if (createdAt == null || expiresAt == null) return;

    final DateTime expiry = DateTime.fromMillisecondsSinceEpoch(expiresAt);
    if (DateTime.now().isAfter(expiry)) return;

    final Ecosystem? existing = _ecosystems[ecosystemId];
    if (existing != null && existing.contains(deviceId)) return;

    final bool duplicate = _invitations.any(
      (Invitation invitation) =>
          invitation.id == invitationId ||
          (invitation.isIncoming &&
              invitation.ecosystemId == ecosystemId &&
              invitation.isPending),
    );
    if (duplicate) return;

    final List<Map<String, Object?>> members =
        frame.objectList('members') ?? const [];
    final Invitation invitation = Invitation(
      id: invitationId,
      ecosystemId: ecosystemId,
      ecosystemName: name,
      fromDeviceId: fromDeviceId,
      fromDeviceName: _peers[fromDeviceId]?.name ?? 'A nearby device',
      toDeviceId: deviceId,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt),
      expiresAt: expiry,
      members: List<EcosystemMember>.unmodifiable([
        for (final Map<String, Object?> member in members)
          EcosystemMember.fromJson(member),
      ]),
      revision: frame.integer('revision') ?? 1,
      ecosystemCreatedAt: switch (frame.integer('ecosystemCreatedAt')) {
        final int value => DateTime.fromMillisecondsSinceEpoch(value),
        _ => null,
      },
      createdBy: frame.string('createdBy'),
    );
    _invitations.add(invitation);
    if (_notificationsEnabled) {
      _notice = 'New invitation to $name from ${invitation.fromDeviceName}';
    }
    _persist();
    notifyListeners();
  }

  Future<void> _onInviteAccept(String fromDeviceId, IncomingFrame frame) async {
    final String? invitationId = frame.string('invitationId');
    final String? ecosystemId = frame.string('ecosystemId');
    final Map<String, Object?>? memberJson = frame.objectMap('member');
    if (invitationId == null || ecosystemId == null) return;

    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(deviceId)) return;

    final EcosystemMember accepting = memberJson == null || memberJson.isEmpty
        ? EcosystemMember(
            deviceId: fromDeviceId,
            name: _peers[fromDeviceId]?.name ?? 'Nearby device',
            platform: _peers[fromDeviceId]?.platform ?? AppPlatform.unknown,
            joinedAt: DateTime.now(),
          )
        : EcosystemMember.fromJson(memberJson);

    // A member may only accept as itself. Check before consuming the invite.
    if (accepting.deviceId != fromDeviceId) return;

    final int inviteIndex = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId,
    );
    if (inviteIndex >= 0) _invitations.removeAt(inviteIndex);

    if (!ecosystem.contains(fromDeviceId)) {
      final Ecosystem updated = ecosystem.withMembership(
        List<EcosystemMember>.unmodifiable([...ecosystem.members, accepting]),
      );
      _ecosystems[ecosystemId] = updated;
      _persist();
      notifyListeners();
      await _broadcastMembership(updated);
    }
  }

  Future<void> _onInviteReject(String fromDeviceId, IncomingFrame frame) async {
    final String? invitationId = frame.string('invitationId');
    if (invitationId == null) return;
    final int index = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId && !i.isIncoming,
    );
    if (index < 0) return;
    _invitations.removeAt(index);
    _persist();
    notifyListeners();
  }

  Future<void> _onInviteCancel(String fromDeviceId, IncomingFrame frame) async {
    final String? invitationId = frame.string('invitationId');
    if (invitationId == null) return;
    final int index = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId && i.isIncoming,
    );
    if (index < 0) return;
    _invitations.removeAt(index);
    _persist();
    notifyListeners();
  }

  Future<void> _onMembership(String fromDeviceId, IncomingFrame frame) async {
    final Ecosystem incoming;
    try {
      incoming = Ecosystem.fromJson(frame.body);
    } on Object {
      return;
    }
    final Ecosystem? local = _ecosystems[incoming.id];
    if (local == null) return;
    // Only a current member may change an ecosystem, and it may not use a
    // membership snapshot to add itself.
    if (!local.contains(fromDeviceId) || !incoming.contains(fromDeviceId)) {
      return;
    }
    // Immutable fields and the creator's name are never taken from a peer.
    if (incoming.createdBy != local.createdBy ||
        incoming.createdAt != local.createdAt) {
      return;
    }

    if (!incoming.contains(deviceId)) {
      await _removeEcosystemLocal(incoming.id);
      return;
    }
    if (incoming.revision < local.revision) return;

    // Only the creator may rename an ecosystem; other members can still sync
    // membership with a higher revision.
    final Ecosystem accepted = fromDeviceId == local.createdBy
        ? incoming
        : incoming.copyWith(name: local.name);
    if (accepted.revision == local.revision &&
        accepted.name == local.name &&
        _sameMembers(accepted.members, local.members)) {
      return;
    }

    _ecosystems[incoming.id] = accepted;
    _invitations.removeWhere(
      (Invitation invitation) =>
          invitation.isIncoming &&
          invitation.ecosystemId == incoming.id &&
          invitation.fromDeviceId == fromDeviceId &&
          invitation.status == InvitationStatus.accepted,
    );
    _persist();
    notifyListeners();
  }

  Future<void> _onRemoved(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    if (ecosystemId == null) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return;
    if (ecosystem.createdBy != fromDeviceId) return;
    await _removeEcosystemLocal(ecosystemId);
  }

  Future<void> _onLeave(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    if (ecosystemId == null) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(fromDeviceId)) return;
    if (fromDeviceId == deviceId) return;

    final Ecosystem updated = ecosystem.withMembership(
      List<EcosystemMember>.unmodifiable(
        ecosystem.members.where(
          (EcosystemMember member) => member.deviceId != fromDeviceId,
        ),
      ),
    );
    _ecosystems[ecosystemId] = updated;
    _persist();
    notifyListeners();
  }

  Future<void> _onEcosystemDeleted(
    String fromDeviceId,
    IncomingFrame frame,
  ) async {
    final String? ecosystemId = frame.string('ecosystemId');
    if (ecosystemId == null) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || ecosystem.createdBy != fromDeviceId) return;
    await _removeEcosystemLocal(ecosystemId);
  }

  Future<void> _onMessage(String fromDeviceId, IncomingFrame frame) async {
    final String? messageId = frame.string('messageId');
    final String? ecosystemId = frame.string('ecosystemId');
    final String? body = frame.string('body');
    if (messageId == null || ecosystemId == null || body == null) return;

    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    // Only accepted members can write to a table.
    if (ecosystem == null || !ecosystem.contains(fromDeviceId)) return;

    if (!_seenMessageIds.contains(messageId)) {
      final ChatMessage message = ChatMessage(
        id: messageId,
        ecosystemId: ecosystemId,
        senderId: fromDeviceId,
        senderName:
            frame.string('senderName') ??
            _peers[fromDeviceId]?.name ??
            'Nearby device',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          frame.integer('sentAt') ?? DateTime.now().millisecondsSinceEpoch,
        ),
        body: body,
        kind: MessageKind.text,
        status: MessageStatus.sent,
      );
      _seenMessageIds.add(messageId);
      await _logs?.append(message);
      // Only extend the cache when the table is already open; otherwise the
      // history is loaded from disk when the conversation is opened.
      final List<ChatMessage>? cached = _messages[ecosystemId];
      if (cached != null) {
        _messages[ecosystemId] = [...cached, message];
      }
      if (!_visibleTables.contains(ecosystemId)) {
        _unread[ecosystemId] = (_unread[ecosystemId] ?? 0) + 1;
      }
      if (_notificationsEnabled) {
        _notice = 'New message in ${ecosystem.name}';
      }
      notifyListeners();
    }

    await _mesh?.send(fromDeviceId, 'ack', {
      'ecosystemId': ecosystemId,
      'messageIds': [messageId],
    });
  }

  Future<void> _onAck(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    final Object? ids = frame.body['messageIds'];
    if (ecosystemId == null || ids is! List) return;
    // Only a member may acknowledge, and only messages sent from this device.
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(fromDeviceId)) return;
    final List<ChatMessage>? messages = _messages[ecosystemId];
    if (messages == null) return;
    for (final Object? id in ids) {
      if (id is! String) continue;
      final int index = messages.indexWhere((ChatMessage m) => m.id == id);
      if (index < 0 || !messages[index].mine) continue;
      await _setStatus(ecosystemId, id, MessageStatus.delivered);
    }
  }

  // ---------------------------------------------------------------- helpers

  static bool _sameMembers(List<EcosystemMember> a, List<EcosystemMember> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].deviceId != b[i].deviceId || a[i].name != b[i].name) {
        return false;
      }
    }
    return true;
  }

  EcosystemMember _selfMember(DateTime now) => EcosystemMember(
    deviceId: deviceId,
    name: deviceName,
    platform: devicePlatform,
    joinedAt: now,
  );

  Invitation _newInvitation(
    Ecosystem ecosystem,
    String targetDeviceId,
    DateTime now,
  ) {
    return Invitation(
      id: 'inv_${Wire.randomNonce(10)}',
      ecosystemId: ecosystem.id,
      ecosystemName: ecosystem.name,
      fromDeviceId: deviceId,
      fromDeviceName: deviceName,
      toDeviceId: targetDeviceId,
      createdAt: now,
      expiresAt: now.add(Wire.invitationLifetime),
      members: ecosystem.members,
      revision: ecosystem.revision,
      ecosystemCreatedAt: ecosystem.createdAt,
      createdBy: ecosystem.createdBy,
      direction: InvitationDirection.outgoing,
    );
  }

  Map<String, Object?> _invitationBody(Invitation invitation) => {
    'invitationId': invitation.id,
    'ecosystemId': invitation.ecosystemId,
    'name': invitation.ecosystemName,
    'revision': invitation.revision,
    'createdAt': invitation.createdAt.millisecondsSinceEpoch,
    'expiresAt': invitation.expiresAt.millisecondsSinceEpoch,
    'ecosystemCreatedAt': invitation.ecosystemCreatedAt?.millisecondsSinceEpoch,
    'createdBy': invitation.createdBy,
    'members': [
      for (final EcosystemMember member in invitation.members) member.toJson(),
    ],
  };

  Map<String, Object?> _messageBody(ChatMessage message) => {
    'messageId': message.id,
    'ecosystemId': message.ecosystemId,
    'kind': message.kind.name,
    'body': message.body,
    'sentAt': message.createdAt.millisecondsSinceEpoch,
    'senderName': message.senderName,
  };

  Future<void> _removeEcosystemLocal(
    String ecosystemId, {
    bool deleteHistory = true,
  }) async {
    _ecosystems.remove(ecosystemId);
    _messages.remove(ecosystemId);
    _unread.remove(ecosystemId);
    _historyComplete.remove(ecosystemId);
    _invitations.removeWhere(
      (Invitation invitation) => invitation.ecosystemId == ecosystemId,
    );
    if (deleteHistory) await _logs?.delete(ecosystemId);
    _persist();
    notifyListeners();
  }

  void _pruneExpiredInvitations({bool notify = true}) {
    final int before = _invitations.length;
    // Expired pending invites are dropped; accepted ones stay for offline
    // resend until the inviter confirms membership.
    _invitations.removeWhere((Invitation invitation) {
      if (invitation.status == InvitationStatus.accepted) return false;
      if (invitation.status == InvitationStatus.pending &&
          DateTime.now().isAfter(invitation.expiresAt)) {
        return true;
      }
      return false;
    });
    if (_invitations.length != before) {
      _persist();
      if (notify) notifyListeners();
    }
  }

  void _persist() {
    final AppRepository? repository = _repository;
    if (repository == null) return;
    final List<Ecosystem> ecosystems = _ecosystems.values.toList();
    final List<Invitation> invitations = List<Invitation>.of(_invitations);
    final Map<String, Object?> settings = {
      'autoScan': _autoScan,
      'motion': _motionEnabled,
      'notifications': _notificationsEnabled,
    };
    _saveChain = _saveChain
        .then(
          (_) => repository.saveState(
            ecosystems: ecosystems,
            invitations: invitations,
            settings: settings,
          ),
        )
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _invitationTimer?.cancel();
    _meshSubscription?.cancel();
    unawaited(_mesh?.dispose());
    _mesh = null;
    super.dispose();
  }
}

/// Provides the controller to the widget tree and rebuilds on change.
class EcosystemScope extends InheritedNotifier<EcosystemController> {
  const EcosystemScope({
    super.key,
    required EcosystemController controller,
    required super.child,
  }) : super(notifier: controller);

  static EcosystemController of(BuildContext context) {
    final EcosystemScope? scope = context
        .dependOnInheritedWidgetOfExactType<EcosystemScope>();
    assert(scope?.notifier != null, 'No EcosystemScope above this widget.');
    return scope!.notifier!;
  }

  /// Reads the controller without subscribing to rebuilds.
  static EcosystemController read(BuildContext context) {
    final EcosystemScope? scope = context
        .getInheritedWidgetOfExactType<EcosystemScope>();
    assert(scope?.notifier != null, 'No EcosystemScope above this widget.');
    return scope!.notifier!;
  }
}
