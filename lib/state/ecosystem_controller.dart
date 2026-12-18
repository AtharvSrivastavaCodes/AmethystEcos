import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../core/platform/app_platform.dart';
import '../data/identity/local_identity.dart';
import '../data/identity/secret_store.dart';
import '../data/models/chat_message.dart';
import '../data/models/ecosystem.dart';
import '../data/models/ecosystem_device.dart';
import '../data/models/invitation.dart';
import '../data/net/lan_mesh.dart';
import '../data/net/network_info.dart';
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
    this.secretStore,
  });

  final Directory? storageDirectory;
  final MeshBuilder? meshBuilder;
  final bool enableMesh;

  /// Override for secure key storage. Production uses the OS key store.
  final SecretStore? secretStore;

  AppRepository? _repository;
  LanMesh? _mesh;
  StreamSubscription<MeshEvent>? _meshSubscription;
  LocalIdentity? _identity;
  NetworkSnapshot? _network;

  final Map<String, Ecosystem> _ecosystems = {};
  final List<Invitation> _invitations = [];
  final Map<String, EcosystemDevice> _peers = {};
  final Map<String, List<ChatMessage>> _messages = {};
  final Map<String, int> _unread = {};
  final Map<String, bool> _historyComplete = {};
  final Set<String> _visibleTables = {};
  final Set<String> _loadedTables = {};

  // Per-ecosystem message index: known message IDs and sender sequence owners.
  // Loaded once from SQLite so deduplication and sync also cover older pages
  // that are not in the open chat cache.
  final Map<String, Set<String>> _knownIds = {};
  final Map<String, Map<String, Map<int, String>>> _seqOwners = {};
  final Set<String> _indexedEcosystems = {};
  final Map<String, Future<void>> _indexFutures = {};
  Future<void> _frameChain = Future<void>.value();

  bool _ready = false;
  bool _initializing = false;
  bool _disposed = false;
  bool _scanning = false;
  String? _error;
  String? _notice;
  bool _autoScan = true;
  bool _motionEnabled = true;
  bool _notificationsEnabled = false;
  bool _onboarded = false;
  String? _lastEcosystemId;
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
  NetworkSnapshot? get network => _network;

  /// True on first launch until the user confirms a device display name.
  bool get needsOnboarding => _ready && _error == null && !_onboarded;

  /// The ecosystem the user opened most recently, restored on the next start.
  String? get lastEcosystemId => _lastEcosystemId;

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

  /// IDs of the members currently online in [ecosystem], including this
  /// device whenever it is a member.
  Set<String> onlineMemberIds(Ecosystem ecosystem) {
    return {
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId == deviceId ||
            deviceFor(member.deviceId)?.isOnline == true)
          member.deviceId,
    };
  }

  int onlineMembers(Ecosystem ecosystem) => onlineMemberIds(ecosystem).length;

  List<Ecosystem> get ecosystems {
    final List<Ecosystem> list = _ecosystems.values.toList()
      ..sort((Ecosystem a, Ecosystem b) => b.createdAt.compareTo(a.createdAt));
    return List<Ecosystem>.unmodifiable(list);
  }

  Ecosystem? ecosystemById(String id) => _ecosystems[id];

  List<Invitation> get incomingInvitations =>
      _pendingInvitations(incoming: true);

  List<Invitation> get outgoingInvitations =>
      _pendingInvitations(incoming: false);

  List<Invitation> _pendingInvitations({required bool incoming}) {
    return _invitations
        .where((Invitation i) => i.isIncoming == incoming && i.isPending)
        .toList()
      ..sort(
        (Invitation a, Invitation b) => b.createdAt.compareTo(a.createdAt),
      );
  }

  int get pendingInvitationCount => incomingInvitations.length;

  List<ChatMessage> messagesFor(String ecosystemId) =>
      List<ChatMessage>.unmodifiable(_messages[ecosystemId] ?? const []);

  bool historyLoaded(String ecosystemId) => _loadedTables.contains(ecosystemId);
  bool historyComplete(String ecosystemId) =>
      _historyComplete[ecosystemId] ?? false;
  int unreadFor(String ecosystemId) => _unread[ecosystemId] ?? 0;

  bool isConnected(String deviceId) => _mesh?.isConnected(deviceId) ?? false;

  // ------------------------------------------------------------ lifecycle

  Future<void> _resetRuntimeState() async {
    _invitationTimer?.cancel();
    _invitationTimer = null;
    await _meshSubscription?.cancel();
    _meshSubscription = null;
    final LanMesh? mesh = _mesh;
    _mesh = null;
    if (mesh != null) await mesh.dispose();
    _identity = null;
    _network = null;
    _ecosystems.clear();
    _invitations.clear();
    _peers.clear();
    _messages.clear();
    _unread.clear();
    _historyComplete.clear();
    _visibleTables.clear();
    _loadedTables.clear();
    _knownIds.clear();
    _seqOwners.clear();
    _indexedEcosystems.clear();
    _indexFutures.clear();
    _autoScan = true;
    _motionEnabled = true;
    _notificationsEnabled = false;
    _onboarded = false;
    _lastEcosystemId = null;
    _scanning = false;
    _notice = null;
    _error = null;
  }

  Future<void> initialize() async {
    if (_initializing || _ready || _disposed) return;
    _initializing = true;
    await _resetRuntimeState();
    _notify();
    try {
      final AppRepository repository = await openAppRepository(
        directory: storageDirectory,
      );
      _repository = repository;

      final LocalIdentity identity = kIsWeb
          ? await IdentityService.loadOrCreateInMemory(secrets: secretStore)
          : await IdentityService.loadOrCreate(
              repository.identityFile,
              secrets: secretStore,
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
      _onboarded = state.settings['onboarded'] as bool? ?? false;
      final Object? lastId = state.settings['lastEcosystemId'];
      _lastEcosystemId = lastId is String && _ecosystems.containsKey(lastId)
          ? lastId
          : null;

      // Known devices survive restarts and stay visible as offline hints.
      await repository.pruneKnownDevices(olderThanDays: 7);
      for (final EcosystemDevice device
          in await repository.loadKnownDevices()) {
        _peers[device.id] = device;
      }
      _network = await NetworkInfoService.snapshot();

      _pruneExpiredInvitations(notify: false);

      if (enableMesh && !kIsWeb) {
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
      await _resetRuntimeState();
      _error = 'Could not start AmethystEcos: $error';
      _ready = true;
      final AppRepository? failed = _repository;
      _repository = null;
      try {
        await failed?.close();
      } on Object {
        // Already closed or never opened.
      }
    } finally {
      _initializing = false;
      _notify();
    }
  }

  /// Tries startup again after a recoverable failure, such as a keyring that
  /// was not running when the app opened.
  Future<void> retryInitialize() async {
    if (_initializing || _disposed) return;
    _error = null;
    _ready = false;
    _notify();
    await initialize();
  }

  Future<void> setActive(bool active) async {
    await _mesh?.setActive(active);
  }

  /// Refreshes interface and Wi-Fi diagnostics shown in Settings and on the
  /// Devices tab.
  Future<void> refreshNetwork() async {
    _network = await NetworkInfoService.snapshot();
    _notify();
  }

  /// Asks the platform for access to the Wi-Fi name, then refreshes the
  /// network snapshot. Android shows a runtime permission dialog; Windows and
  /// Linux answer immediately.
  Future<bool> requestWifiAccess() async {
    final bool granted = await NetworkInfoService.requestWifiPermission();
    await refreshNetwork();
    return granted;
  }

  /// Renames this device without changing its device ID or keys. The new name
  /// is persisted and announced to ecosystems this device belongs to.
  Future<bool> renameDevice(String name) async {
    final LocalIdentity? current = _identity;
    final AppRepository? repository = _repository;
    final String trimmed = name.trim();
    if (current == null || repository == null || trimmed.isEmpty) return false;
    if (trimmed == current.name) return true;

    final LocalIdentity updated = current.copyWith(
      name: trimmed,
      lastSeenAt: DateTime.now(),
    );
    if (!kIsWeb) {
      await IdentityService.saveMetadata(repository.identityFile, updated);
    }
    _identity = updated;
    // Beacons and new handshakes must use the new name right away; without
    // this, peers keep seeing the default name until the app restarts.
    _mesh?.updateIdentity(updated);

    final List<Ecosystem> changed = [];
    for (final Ecosystem ecosystem in List<Ecosystem>.of(_ecosystems.values)) {
      if (!ecosystem.contains(deviceId)) continue;
      final List<EcosystemMember> members = [
        for (final EcosystemMember member in ecosystem.members)
          if (member.deviceId == deviceId)
            member.copyWith(name: trimmed)
          else
            member,
      ];
      final Ecosystem next = ecosystem.withMembership(
        List<EcosystemMember>.unmodifiable(members),
      );
      _ecosystems[ecosystem.id] = next;
      changed.add(next);
    }
    _persist();
    _notify();
    for (final Ecosystem ecosystem in changed) {
      await _broadcastMembership(ecosystem);
    }
    return true;
  }

  /// Finishes first-launch setup: saves the chosen display name and keeps
  /// the existing device ID and keys.
  Future<bool> completeOnboarding(String name) async {
    final String trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    final bool renamed = await renameDevice(trimmed);
    if (!renamed) return false;
    _onboarded = true;
    _persist();
    _notify();
    return true;
  }

  /// Remembers which ecosystem workspace was opened last.
  void markEcosystemOpened(String ecosystemId) {
    if (!_ecosystems.containsKey(ecosystemId)) return;
    if (_lastEcosystemId == ecosystemId) return;
    _lastEcosystemId = ecosystemId;
    _persist();
  }

  /// Manual fallback when broadcast discovery is blocked by the network.
  Future<bool> connectToEndpoint(String address, int port) async {
    final LanMesh? mesh = _mesh;
    if (mesh == null) {
      _notice = 'Local network is not running on this device.';
      _notify();
      return false;
    }
    try {
      await mesh.connectToEndpoint(address, port);
      _notice = 'Trying to connect to $address:$port…';
      _notify();
      return true;
    } on Object catch (error) {
      _notice = 'Could not connect to $address:$port: $error';
      _notify();
      return false;
    }
  }

  void clearNotice() {
    if (_notice == null) return;
    _notice = null;
    _notify();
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
    if (_disposed) return;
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
        unawaited(_repository?.upsertKnownDevice(device));
        if (changed) _notify();
      case MeshPeerLost(:final String deviceId):
        // Keep the device in the list so it can show as idle or offline and
        // still receive invitations when it returns. Drop only very old ones.
        final EcosystemDevice? device = _peers[deviceId];
        if (device == null) return;
        if (DateTime.now().difference(device.lastSeen).inDays > 7) {
          _peers.remove(deviceId);
          unawaited(_repository?.pruneKnownDevices(olderThanDays: 7));
        }
        _notify();
      case MeshPeerConnected(:final EcosystemDevice device):
        _peers[device.id] = device.copyWith(lastSeen: DateTime.now());
        final EcosystemDevice connected = _peers[device.id]!;
        unawaited(_repository?.upsertKnownDevice(connected));
        unawaited(_syncWithPeer(device.id));
        _notify();
      case MeshPeerDisconnected():
        _notify();
      case MeshScanChanged(:final bool scanning):
        if (_scanning == scanning) return;
        _scanning = scanning;
        _notify();
      case MeshNotice(:final String message):
        _notice = message;
        _notify();
      case MeshFrame(:final String deviceId, :final IncomingFrame frame):
        _notice = null;
        // Frames must run in arrival order: dedupe and sequence checks read
        // and update shared state, so do not let a later frame overtake one.
        _frameChain = _frameChain
            .then((_) => _handleFrame(deviceId, frame))
            .catchError((Object _) {});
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
    _notify();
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
    _notify();
    await _broadcastMembership(updated);
  }

  /// Adds another discovered device to an existing ecosystem.
  Future<bool> inviteDevice(String ecosystemId, String targetDeviceId) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(deviceId)) return false;
    // Only the creator (administrator) may add members to an ecosystem.
    if (ecosystem.createdBy != deviceId) return false;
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
    _notify();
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
    _notify();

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

    // A stale invitation must never roll back an ecosystem this device has
    // already joined through another path.
    if (_ecosystems[invitation.ecosystemId]?.contains(deviceId) ?? false) {
      _invitations.removeAt(index);
      _persist();
      _notify();
      return;
    }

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
    _notify();

    await _sendAcceptance(invitation);
  }

  Future<void> rejectInvitation(String invitationId) async {
    final int index = _invitations.indexWhere(
      (Invitation i) => i.id == invitationId,
    );
    if (index < 0) return;
    final Invitation invitation = _invitations[index];
    if (!invitation.isIncoming || !invitation.isPending) return;
    _invitations.removeAt(index);
    _persist();
    _notify();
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
    if (invitation.isIncoming || !invitation.isPending) return;
    _invitations.removeAt(index);
    _persist();
    _notify();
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
    if (_loadedTables.contains(ecosystemId)) {
      _notify();
      return;
    }
    final AppRepository? repository = _repository;
    if (repository == null) return;
    await _ensureIndex(ecosystemId);
    final List<ChatMessage> page = await repository.loadLatest(
      ecosystemId,
      mineDeviceId: deviceId,
    );
    if (_disposed) return;
    // A message can be written before the table is opened. Merge that cache
    // with the stored page so nothing disappears or appears twice.
    final Map<String, ChatMessage> merged = {
      for (final ChatMessage message in page) message.id: message,
      for (final ChatMessage message in _messages[ecosystemId] ?? const [])
        message.id: message,
    };
    _messages[ecosystemId] = merged.values.toList()..sort(_compareMessages);
    _loadedTables.add(ecosystemId);
    _historyComplete[ecosystemId] = page.length < 60;
    _notify();
  }

  Future<void> loadOlder(String ecosystemId) async {
    final AppRepository? repository = _repository;
    final List<ChatMessage> current = _messages[ecosystemId] ?? const [];
    if (repository == null ||
        !_loadedTables.contains(ecosystemId) ||
        current.isEmpty ||
        historyComplete(ecosystemId)) {
      return;
    }
    final List<ChatMessage> older = await repository.loadOlder(
      ecosystemId,
      mineDeviceId: deviceId,
      oldestId: current.first.id,
    );
    _historyComplete[ecosystemId] = older.length < 60;
    if (older.isNotEmpty) {
      _messages[ecosystemId] = [...older, ...current];
    }
    _notify();
  }

  Future<void> _ensureIndex(String ecosystemId) async {
    if (_indexedEcosystems.contains(ecosystemId)) return;
    final Future<void> pending = _indexFutures.putIfAbsent(
      ecosystemId,
      () async {
        try {
          final AppRepository? repository = _repository;
          final List<MessageMeta> index = repository == null
              ? const <MessageMeta>[]
              : await repository.loadMessageIndex(ecosystemId);
          final Set<String> ids = _knownIds.putIfAbsent(
            ecosystemId,
            () => <String>{},
          );
          final Map<String, Map<int, String>> owners = _seqOwners.putIfAbsent(
            ecosystemId,
            () => <String, Map<int, String>>{},
          );
          for (final MessageMeta meta in index) {
            ids.add(meta.id);
            if (meta.seq > 0) {
              owners
                  .putIfAbsent(meta.senderId, () => <int, String>{})
                  .putIfAbsent(meta.seq, () => meta.id);
            }
          }
          _indexedEcosystems.add(ecosystemId);
        } finally {
          _indexFutures.remove(ecosystemId);
        }
      },
    );
    await pending;
  }

  int _nextSequence(String ecosystemId, String senderId) {
    final Map<int, String>? owned = _seqOwners[ecosystemId]?[senderId];
    if (owned == null || owned.isEmpty) return 1;
    return owned.keys.reduce((int a, int b) => a > b ? a : b) + 1;
  }

  void markRead(String ecosystemId) {
    if ((_unread[ecosystemId] ?? 0) == 0) return;
    _unread[ecosystemId] = 0;
    _notify();
  }

  Future<void> sendMessage(String ecosystemId, String text) async {
    final String body = text.trim();
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (body.isEmpty || ecosystem == null || !ecosystem.contains(deviceId)) {
      return;
    }

    await _ensureIndex(ecosystemId);
    final ChatMessage message = ChatMessage(
      id: 'msg_${Wire.randomNonce(10)}',
      ecosystemId: ecosystemId,
      senderId: deviceId,
      senderName: deviceName,
      createdAt: DateTime.now(),
      body: body,
      status: MessageStatus.queued,
      mine: true,
      seq: _nextSequence(ecosystemId, deviceId),
      protocolVersion: Wire.version,
    );

    // Persist before transmission so a failed send never loses the message.
    await _repository?.appendMessage(message);
    _knownIds.putIfAbsent(ecosystemId, () => <String>{}).add(message.id);
    _seqOwners
            .putIfAbsent(ecosystemId, () => <String, Map<int, String>>{})
            .putIfAbsent(deviceId, () => <int, String>{})[message.seq] =
        message.id;
    _messages.putIfAbsent(ecosystemId, () => <ChatMessage>[]).add(message);
    _unread[ecosystemId] = 0;
    _notify();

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
    if (messages == null) {
      await _repository?.updateMessageStatus(ecosystemId, messageId, status);
      return;
    }
    final int index = messages.indexWhere((ChatMessage m) => m.id == messageId);
    if (index < 0) return;
    if (messages[index].status == status) return;
    await _repository?.updateMessageStatus(ecosystemId, messageId, status);
    _messages[ecosystemId] = [
      ...messages.sublist(0, index),
      messages[index].copyWith(status: status),
      ...messages.sublist(index + 1),
    ];
    _notify();
  }

  // ---------------------------------------------------------------- settings

  void setAutoScan(bool value) {
    if (_autoScan == value) return;
    _autoScan = value;
    _persist();
    _notify();
  }

  void setMotionEnabled(bool value) {
    if (_motionEnabled == value) return;
    _motionEnabled = value;
    _persist();
    _notify();
  }

  void setNotificationsEnabled(bool value) {
    if (_notificationsEnabled == value) return;
    _notificationsEnabled = value;
    _persist();
    _notify();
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

    await _sendSyncState(peerId);
  }

  /// Tells a peer the highest sequence number we have per sender for every
  /// ecosystem we share. The peer answers with any messages we are missing;
  /// the same exchange runs in the other direction, so offline history heals
  /// on reconnect without timestamps being the only signal.
  Future<void> _sendSyncState(String peerId) async {
    final LanMesh? mesh = _mesh;
    final AppRepository? repository = _repository;
    if (mesh == null || repository == null) return;
    final Map<String, Map<String, int>> ecosystems = {};
    for (final Ecosystem ecosystem in _ecosystems.values) {
      if (!ecosystem.contains(deviceId) || !ecosystem.contains(peerId)) {
        continue;
      }
      await _ensureIndex(ecosystem.id);
      ecosystems[ecosystem.id] = await repository.maxSequences(ecosystem.id);
    }
    if (ecosystems.isEmpty) return;
    await mesh.send(peerId, 'syncState', {
      'protocolVersion': Wire.version,
      'ecosystems': ecosystems,
    });
  }

  Future<void> _onSyncState(String fromDeviceId, IncomingFrame frame) async {
    final int? version = frame.integer('protocolVersion');
    if (version != null && version != Wire.version) return;
    final Object? raw = frame.body['ecosystems'];
    if (raw is! Map) return;
    final LanMesh? mesh = _mesh;
    final AppRepository? repository = _repository;
    if (mesh == null || repository == null) return;

    for (final MapEntry<Object?, Object?> entry in raw.entries) {
      final Object? ecosystemId = entry.key;
      final Object? haveRaw = entry.value;
      if (ecosystemId is! String || haveRaw is! Map) continue;
      final Ecosystem? ecosystem = _ecosystems[ecosystemId];
      if (ecosystem == null ||
          !ecosystem.contains(fromDeviceId) ||
          !ecosystem.contains(deviceId)) {
        continue;
      }
      final Map<String, Object?> peerHave = Map<String, Object?>.from(haveRaw);
      await _ensureIndex(ecosystemId);
      final Map<String, int> localMax = await repository.maxSequences(
        ecosystemId,
      );
      for (final MapEntry<String, int> sender in localMax.entries) {
        // Never send another ecosystem's messages or messages from a device
        // that is not a member of this ecosystem.
        if (!ecosystem.contains(sender.key)) continue;
        final int peerSeq = (peerHave[sender.key] as num?)?.toInt() ?? 0;
        if (sender.value <= peerSeq) continue;
        int cursor = peerSeq;
        while (true) {
          final List<ChatMessage> batch = await repository.messagesAfter(
            ecosystemId,
            sender.key,
            cursor,
            mineDeviceId: deviceId,
          );
          if (batch.isEmpty) break;
          for (final ChatMessage message in batch) {
            await mesh.send(fromDeviceId, 'msg', _messageBody(message));
          }
          cursor = batch.last.seq;
          if (batch.length < 200) break;
        }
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
    if (_disposed || fromDeviceId != frame.from) return;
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
        case 'syncState':
          await _onSyncState(fromDeviceId, frame);
        default:
          return;
      }
    } on Object catch (error) {
      _notice = 'Ignored a malformed update: $error';
      _notify();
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
    _notify();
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

    // There must be a real pending invitation for this device and ecosystem.
    // Otherwise any connected device could claim a place in the table.
    final int inviteIndex = _invitations.indexWhere(
      (Invitation i) =>
          !i.isIncoming &&
          i.id == invitationId &&
          i.ecosystemId == ecosystemId &&
          i.toDeviceId == fromDeviceId,
    );
    if (inviteIndex < 0) return;
    if (!_invitations[inviteIndex].isPending) return;
    _invitations.removeAt(inviteIndex);

    if (!ecosystem.contains(fromDeviceId)) {
      final Ecosystem updated = ecosystem.withMembership(
        List<EcosystemMember>.unmodifiable([...ecosystem.members, accepting]),
      );
      _ecosystems[ecosystemId] = updated;
      _persist();
      _notify();
      await _broadcastMembership(updated);
    }
  }

  Future<void> _onInviteReject(String fromDeviceId, IncomingFrame frame) async {
    final String? invitationId = frame.string('invitationId');
    if (invitationId == null) return;
    final int index = _invitations.indexWhere(
      (Invitation i) =>
          i.id == invitationId && !i.isIncoming && i.toDeviceId == fromDeviceId,
    );
    if (index < 0) return;
    _invitations.removeAt(index);
    _persist();
    _notify();
  }

  Future<void> _onInviteCancel(String fromDeviceId, IncomingFrame frame) async {
    final String? invitationId = frame.string('invitationId');
    if (invitationId == null) return;
    final int index = _invitations.indexWhere(
      (Invitation i) =>
          i.id == invitationId &&
          i.isIncoming &&
          i.fromDeviceId == fromDeviceId,
    );
    if (index < 0) return;
    _invitations.removeAt(index);
    _persist();
    _notify();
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
    // Timestamps travel as milliseconds, so compare at that precision: the
    // creator's in-memory DateTime can hold microseconds that the peer never
    // receives.
    if (incoming.createdBy != local.createdBy ||
        incoming.createdAt.millisecondsSinceEpoch !=
            local.createdAt.millisecondsSinceEpoch) {
      return;
    }

    if (incoming.revision < local.revision) return;

    // Only the creator (administrator) may change who is in the ecosystem,
    // including removing this device from the local member list.
    final bool sameMemberIds = _sameMemberIds(incoming.members, local.members);
    final bool selfRemoved = !incoming.contains(deviceId);
    if (!sameMemberIds || selfRemoved) {
      if (fromDeviceId != local.createdBy) return;
    } else if (fromDeviceId != local.createdBy) {
      // A regular member may only publish its own display-name change. It may
      // not alter platform or join time for any member.
      for (final EcosystemMember member in incoming.members) {
        final EcosystemMember? previous = local.member(member.deviceId);
        if (previous == null) return;
        if (previous.platform != member.platform ||
            previous.joinedAt.millisecondsSinceEpoch !=
                member.joinedAt.millisecondsSinceEpoch) {
          return;
        }
        if (previous.name != member.name && member.deviceId != fromDeviceId) {
          return;
        }
      }
    }
    if (selfRemoved) {
      await _removeEcosystemLocal(incoming.id);
      return;
    }

    // Two devices can bump the revision at the same time (for example a
    // member renames while the creator accepts an invitation). At an equal
    // revision, accept only the sender's own display-name change and merge
    // just that field, so no device overwrites another device's name.
    if (incoming.revision == local.revision) {
      EcosystemMember? renamed;
      for (final EcosystemMember member in local.members) {
        final EcosystemMember? other = incoming.member(member.deviceId);
        if (other == null) return;
        if (member.platform != other.platform ||
            member.joinedAt.millisecondsSinceEpoch !=
                other.joinedAt.millisecondsSinceEpoch) {
          return;
        }
        if (member.name != other.name) {
          if (member.deviceId != fromDeviceId) return;
          renamed = member.copyWith(name: other.name);
        }
      }
      if (renamed == null) return;
      // Keep the same revision: only the name is merged, and no membership
      // change happened that other members would need to be told about.
      final Ecosystem merged = local.copyWith(
        members: List<EcosystemMember>.unmodifiable([
          for (final EcosystemMember member in local.members)
            if (member.deviceId == renamed.deviceId) renamed else member,
        ]),
      );
      _ecosystems[incoming.id] = merged;
      _persist();
      _notify();
      return;
    }

    // Only the creator may rename an ecosystem; other members can still sync
    // membership with a higher revision.
    final Ecosystem accepted = fromDeviceId == local.createdBy
        ? incoming
        : incoming.copyWith(name: local.name);

    _ecosystems[incoming.id] = accepted;
    _invitations.removeWhere(
      (Invitation invitation) =>
          invitation.isIncoming &&
          invitation.ecosystemId == incoming.id &&
          invitation.fromDeviceId == fromDeviceId &&
          invitation.status == InvitationStatus.accepted,
    );
    _persist();
    _notify();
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
    _notify();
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

    // Reject unknown protocol versions and messages without a sequence number.
    final int protocolVersion = frame.integer('protocolVersion') ?? 1;
    if (protocolVersion != Wire.version) return;
    final int? seq = frame.integer('seq');
    if (seq == null || seq <= 0) return;

    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    // Only accepted members can write to a table.
    if (ecosystem == null || !ecosystem.contains(fromDeviceId)) return;

    // A relayed message keeps the original sender ID in its body. The relay
    // must be a member too, and the original sender must still be a member.
    final String senderId = frame.string('senderId') ?? fromDeviceId;
    if (senderId != fromDeviceId) {
      if (senderId == deviceId || !ecosystem.contains(senderId)) return;
    }

    await _ensureIndex(ecosystemId);
    final Set<String> ids = _knownIds.putIfAbsent(
      ecosystemId,
      () => <String>{},
    );
    final Map<String, Map<int, String>> owners = _seqOwners.putIfAbsent(
      ecosystemId,
      () => <String, Map<int, String>>{},
    );
    final Map<int, String> senderOwners = owners.putIfAbsent(
      senderId,
      () => <int, String>{},
    );

    if (!ids.contains(messageId)) {
      // A sender may not reuse a sequence number for a different message.
      final String? owner = senderOwners[seq];
      if (owner != null && owner != messageId) {
        await _mesh?.send(fromDeviceId, 'ack', {
          'ecosystemId': ecosystemId,
          'messageIds': [messageId],
        });
        return;
      }

      final ChatMessage message = ChatMessage(
        id: messageId,
        ecosystemId: ecosystemId,
        senderId: senderId,
        senderName:
            frame.string('senderName') ??
            _peers[senderId]?.name ??
            'Nearby device',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          frame.integer('sentAt') ?? DateTime.now().millisecondsSinceEpoch,
        ),
        body: body,
        kind: MessageKind.text,
        status: MessageStatus.sent,
        seq: seq,
        protocolVersion: protocolVersion,
      );
      ids.add(messageId);
      senderOwners[seq] = messageId;
      await _repository?.appendMessage(message);
      // Only extend the cache when the table is already open; keep it in
      // chronological order because sync can deliver older messages late.
      final List<ChatMessage>? cached = _messages[ecosystemId];
      if (cached != null) {
        final List<ChatMessage> next = [...cached, message]
          ..sort(_compareMessages);
        _messages[ecosystemId] = next;
      }
      if (!_visibleTables.contains(ecosystemId)) {
        _unread[ecosystemId] = (_unread[ecosystemId] ?? 0) + 1;
      }
      if (_notificationsEnabled) {
        _notice = 'New message in ${ecosystem.name}';
      }
      _notify();

      // Relay to other connected members so chat works without any single
      // device being an always-online relay.
      final List<String> relay = [
        for (final EcosystemMember member in ecosystem.members)
          if (member.deviceId != deviceId &&
              member.deviceId != fromDeviceId &&
              isConnected(member.deviceId))
            member.deviceId,
      ];
      if (relay.isNotEmpty) {
        await _mesh?.broadcast(relay, 'msg', _messageBody(message));
      }
    }

    await _mesh?.send(fromDeviceId, 'ack', {
      'ecosystemId': ecosystemId,
      'messageIds': [messageId],
    });
  }

  static int _compareMessages(ChatMessage a, ChatMessage b) {
    final int byTime = a.createdAt.compareTo(b.createdAt);
    if (byTime != 0) return byTime;
    return a.id.compareTo(b.id);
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

  static bool _sameMemberIds(List<EcosystemMember> a, List<EcosystemMember> b) {
    if (a.length != b.length) return false;
    final Set<String> ids = {
      for (final EcosystemMember member in b) member.deviceId,
    };
    return a.every((EcosystemMember member) => ids.contains(member.deviceId));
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
    'senderId': message.senderId,
    'kind': message.kind.name,
    'body': message.body,
    'sentAt': message.createdAt.millisecondsSinceEpoch,
    'senderName': message.senderName,
    'seq': message.seq,
    'protocolVersion': message.protocolVersion,
  };

  Future<void> _removeEcosystemLocal(
    String ecosystemId, {
    bool deleteHistory = true,
  }) async {
    _ecosystems.remove(ecosystemId);
    if (_lastEcosystemId == ecosystemId) {
      _lastEcosystemId = null;
    }
    _messages.remove(ecosystemId);
    _unread.remove(ecosystemId);
    _historyComplete.remove(ecosystemId);
    _loadedTables.remove(ecosystemId);
    _knownIds.remove(ecosystemId);
    _seqOwners.remove(ecosystemId);
    _indexedEcosystems.remove(ecosystemId);
    _indexFutures.remove(ecosystemId);
    _invitations.removeWhere(
      (Invitation invitation) => invitation.ecosystemId == ecosystemId,
    );
    if (deleteHistory) await _repository?.deleteMessages(ecosystemId);
    _persist();
    _notify();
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
      if (notify) _notify();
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
      'onboarded': _onboarded,
      'lastEcosystemId': _lastEcosystemId,
    };
    _saveChain = _saveChain
        .then(
          (_) => repository.saveState(
            ecosystems: ecosystems,
            invitations: invitations,
            settings: settings,
          ),
        )
        .catchError((Object error) {
          _notice = 'Could not save local data: $error';
          _notify();
        });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _invitationTimer?.cancel();
    _meshSubscription?.cancel();
    unawaited(_mesh?.dispose());
    _mesh = null;
    final AppRepository? repository = _repository;
    _repository = null;
    unawaited(
      _saveChain.whenComplete(() async {
        await repository?.close();
      }),
    );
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
