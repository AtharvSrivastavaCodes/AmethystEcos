import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../core/platform/app_platform.dart';
import '../data/files/file_transfer_service.dart';
import '../data/files/incoming_share.dart';
import '../data/identity/local_identity.dart';
import '../data/identity/secret_store.dart';
import '../data/models/chat_message.dart';
import '../data/models/ecosystem.dart';
import '../data/models/ecosystem_device.dart';
import '../data/models/file_attachment.dart';
import '../data/models/invitation.dart';
import '../data/net/lan_mesh.dart';
import '../data/net/network_info.dart';
import '../data/net/protocol.dart';
import '../data/store/app_repository.dart';
import 'file_transfer_state.dart';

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

  // File sharing state: shared files on disk, active receives/serves, known
  // availability per peer, and UI progress for uploads and downloads.
  FileTransferService? _files;
  final Map<String, DownloadState> _downloads = {};
  final Map<String, FileUploadState> _uploads = {};
  final Map<String, DateTime> _uploadNotifyAt = {};
  final List<IncomingShareFile> _pendingShares = [];
  final Map<String, _ReceiveTransfer> _receives = {};
  final Map<String, _ServeTransfer> _serves = {};
  final Set<String> _pendingServeKeys = {};
  final Map<String, _StartWaiter> _startWaiters = {};
  final Map<String, Map<String, Set<String>>> _peerFiles = {};
  bool _incomingShareListener = false;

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

  /// True only when the shared copy of this file really exists on this device.
  bool hasLocalFile(String ecosystemId, String fileId) =>
      _files?.hasSharedFile(ecosystemId, fileId) ?? false;

  File? localFile(String ecosystemId, String fileId) =>
      _files?.localSharedFile(ecosystemId, fileId);

  DownloadState? downloadState(String ecosystemId, String fileId) =>
      _downloads[_fileKey(ecosystemId, fileId)];

  /// Files being copied into shared storage, with progress and errors.
  List<FileUploadState> get uploads =>
      List<FileUploadState>.unmodifiable(_uploads.values);

  /// Files received from Android's share sheet, waiting for an ecosystem.
  List<IncomingShareFile> get pendingSharedFiles =>
      List<IncomingShareFile>.unmodifiable(_pendingShares);

  /// Where verified downloads are saved on this device.
  String? get downloadsPath => _files?.downloadRoot.path;

  // ------------------------------------------------------------ lifecycle

  Future<void> _resetRuntimeState() async {
    _invitationTimer?.cancel();
    _invitationTimer = null;
    await _meshSubscription?.cancel();
    _meshSubscription = null;
    final LanMesh? mesh = _mesh;
    _mesh = null;
    if (mesh != null) await mesh.dispose();
    _resetFileTransfers();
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

  /// Stops active file work without deleting verified shared files.
  void _resetFileTransfers() {
    for (final _ReceiveTransfer receive in _receives.values) {
      unawaited(_abortReceiveQuietly(receive));
    }
    _receives.clear();
    for (final _ServeTransfer serve in _serves.values) {
      serve.cancel();
    }
    _serves.clear();
    _pendingServeKeys.clear();
    for (final _StartWaiter waiter in _startWaiters.values) {
      if (!waiter.completer.isCompleted) waiter.completer.complete(null);
    }
    _startWaiters.clear();
    _downloads.clear();
    _uploads.clear();
    _uploadNotifyAt.clear();
    _pendingShares.clear();
    _peerFiles.clear();
    _files = null;
  }

  Future<void> _abortReceiveQuietly(_ReceiveTransfer receive) async {
    try {
      await _files?.abortReceive(receive.session, removePartial: false);
    } on Object {
      // Shutting down; the partial file is harmless in the temp folder.
    }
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
      if (!kIsWeb) {
        _files = await FileTransferService.open(
          storageDirectory: storageDirectory,
        );
      }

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

      if (!kIsWeb && Platform.isAndroid) {
        await _listenForIncomingShares();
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
        _peerFiles[device.id] = {};
        unawaited(_repository?.upsertKnownDevice(connected));
        unawaited(_syncWithPeer(device.id));
        _notify();
      case MeshPeerDisconnected(:final String deviceId):
        _onPeerDisconnected(deviceId);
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

  // ------------------------------------------------------------ file sharing

  static String _fileKey(String ecosystemId, String fileId) =>
      '$ecosystemId|$fileId';
  static String _serveKey(String peerId, String ecosystemId, String fileId) =>
      '$peerId|$ecosystemId|$fileId';

  static String _friendlyError(Object error) {
    if (error is FileTransferException) return error.message;
    if (error is TimeoutException) {
      return 'The other device did not answer in time.';
    }
    if (error is FileSystemException) {
      return 'Could not access the file: ${error.message}';
    }
    return error.toString();
  }

  FileAttachment? _findAttachment(String ecosystemId, String fileId) {
    for (final ChatMessage message
        in _messages[ecosystemId] ?? const <ChatMessage>[]) {
      if (message.kind == MessageKind.file &&
          message.attachment?.fileId == fileId) {
        return message.attachment;
      }
    }
    return null;
  }

  void _failDownload(String ecosystemId, String fileId, String message) {
    final String key = _fileKey(ecosystemId, fileId);
    _downloads[key] = DownloadState(
      ecosystemId: ecosystemId,
      fileId: fileId,
      phase: DownloadPhase.failed,
      error: message,
    );
    _notice = message;
    _notify();
  }

  void dismissUpload(String uploadId) {
    if (_uploads.remove(uploadId) != null) {
      _uploadNotifyAt.remove(uploadId);
      _notify();
    }
  }

  /// Copies [path] into the selected ecosystem and posts an attachment message
  /// in its Amethyst Table. Used by desktop drag-and-drop and by Android's
  /// share-sheet flow after the user picks an ecosystem.
  Future<bool> shareFile(
    String ecosystemId,
    String path, {
    String? displayName,
    String? mimeType,
  }) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    final FileTransferService? files = _files;
    if (ecosystem == null || files == null || !ecosystem.contains(deviceId)) {
      _notice = 'Join this ecosystem before sharing files in it.';
      _notify();
      return false;
    }
    final File source = File(path);
    if (!await source.exists()) {
      _notice = 'The selected file no longer exists.';
      _notify();
      return false;
    }
    final String name = sanitizeFileName(
      displayName ?? source.uri.pathSegments.last,
    );
    final int totalBytes;
    try {
      totalBytes = await source.length();
    } on FileSystemException catch (error) {
      _notice = 'Could not read $name: ${error.message}';
      _notify();
      return false;
    }
    if (totalBytes > FileLimits.maxFileBytes) {
      _notice = 'This file is too large to share (limit 1 GiB).';
      _notify();
      return false;
    }
    final String uploadId = 'upload_${Wire.randomNonce(8)}';
    _uploads[uploadId] = FileUploadState(
      id: uploadId,
      name: name,
      totalBytes: totalBytes,
      copiedBytes: 0,
    );
    _notify();
    try {
      final StoredFile stored = await files.importFile(
        ecosystemId: ecosystemId,
        source: source,
        displayName: name,
        mimeType: mimeType ?? guessMimeType(name),
        onProgress: (int copied) {
          final FileUploadState? current = _uploads[uploadId];
          if (current == null) return;
          final DateTime now = DateTime.now();
          final DateTime? last = _uploadNotifyAt[uploadId];
          if (copied - current.copiedBytes < 128 * 1024 &&
              last != null &&
              now.difference(last) < const Duration(milliseconds: 150)) {
            return;
          }
          _uploads[uploadId] = current.copyWith(copiedBytes: copied);
          _uploadNotifyAt[uploadId] = now;
          _notify();
        },
      );
      final FileUploadState? current = _uploads[uploadId];
      if (current != null) {
        _uploads[uploadId] = current.copyWith(
          copiedBytes: totalBytes,
          done: true,
        );
      }
      _notify();
      await _commitSharedFile(ecosystemId, stored);
      unawaited(_removeUploadLater(uploadId));
      _notice = '$name was shared in ${ecosystem.name}.';
      _notify();
      return true;
    } on Object catch (error) {
      final String message = _friendlyError(error);
      final FileUploadState? current = _uploads[uploadId];
      if (current != null) {
        _uploads[uploadId] = current.copyWith(error: message);
      }
      _notice = 'Could not share $name: $message';
      _notify();
      return false;
    }
  }

  Future<void> _removeUploadLater(String uploadId) async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (_uploads.remove(uploadId) != null) {
      _uploadNotifyAt.remove(uploadId);
      _notify();
    }
  }

  Future<void> _commitSharedFile(String ecosystemId, StoredFile stored) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(deviceId)) return;
    await _ensureIndex(ecosystemId);
    final FileAttachment attachment = stored.toAttachment(deviceId);
    final ChatMessage message = ChatMessage(
      id: 'msg_${Wire.randomNonce(10)}',
      ecosystemId: ecosystemId,
      senderId: deviceId,
      senderName: deviceName,
      createdAt: DateTime.now(),
      body: stored.name,
      kind: MessageKind.file,
      attachment: attachment,
      status: MessageStatus.queued,
      mine: true,
      seq: _nextSequence(ecosystemId, deviceId),
      protocolVersion: Wire.version,
    );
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
    await _announceFileToEcosystem(ecosystemId);
  }

  // ------------------------------------------------------ availability sync

  Future<void> _sendFileHaveTo(String peerId) async {
    final LanMesh? mesh = _mesh;
    final FileTransferService? files = _files;
    if (mesh == null || files == null) return;
    final Map<String, Object?> shareMap = {};
    for (final Ecosystem ecosystem in _ecosystems.values) {
      if (!ecosystem.contains(deviceId) || !ecosystem.contains(peerId)) {
        continue;
      }
      final List<String> ids = files.sharedFileIds(ecosystem.id);
      if (ids.isNotEmpty) shareMap[ecosystem.id] = ids;
    }
    if (shareMap.isEmpty) return;
    await mesh.send(peerId, 'fileHave', {'files': shareMap});
  }

  Future<void> _announceFileToEcosystem(String ecosystemId) async {
    final LanMesh? mesh = _mesh;
    final FileTransferService? files = _files;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (mesh == null || files == null || ecosystem == null) return;
    final List<String> ids = files.sharedFileIds(ecosystemId);
    if (ids.isEmpty) return;
    final List<String> recipients = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    if (recipients.isEmpty) return;
    await mesh.broadcast(recipients, 'fileHave', {
      'files': {ecosystemId: ids},
    });
  }

  void _onFileHave(String fromDeviceId, IncomingFrame frame) {
    final Object? raw = frame.body['files'];
    if (raw is! Map) return;
    final Map<String, Set<String>> next = {};
    for (final MapEntry<Object?, Object?> entry in raw.entries) {
      final Object? ecosystemId = entry.key;
      final Object? value = entry.value;
      if (ecosystemId is! String || value is! List) continue;
      final Ecosystem? ecosystem = _ecosystems[ecosystemId];
      if (ecosystem == null ||
          !ecosystem.contains(deviceId) ||
          !ecosystem.contains(fromDeviceId)) {
        continue;
      }
      next[ecosystemId] = {
        for (final Object? item in value)
          if (item is String && FileLimits.isFileId(item)) item,
      };
    }
    if (next.isEmpty) return;
    final Map<String, Set<String>> known = _peerFiles.putIfAbsent(
      fromDeviceId,
      () => <String, Set<String>>{},
    );
    for (final MapEntry<String, Set<String>> entry in next.entries) {
      known[entry.key] = entry.value;
    }
  }

  // --------------------------------------------------------- outbound files

  void _onFileReq(String fromDeviceId, IncomingFrame frame) {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    if (!FileLimits.isEcosystemId(ecosystemId) ||
        !FileLimits.isFileId(fileId)) {
      return;
    }
    final int fromOffset = frame.integer('fromOffset') ?? 0;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    final FileTransferService? files = _files;
    // Only accepted members of this one ecosystem can request its files.
    if (ecosystem == null ||
        files == null ||
        !ecosystem.contains(deviceId) ||
        !ecosystem.contains(fromDeviceId)) {
      return;
    }
    final String key = _serveKey(fromDeviceId, ecosystemId, fileId);
    if (_serves.containsKey(key) || _pendingServeKeys.contains(key)) return;
    final File? file = files.localSharedFile(ecosystemId, fileId);
    if (file == null) {
      unawaited(
        _sendFileError(
          fromDeviceId,
          ecosystemId,
          fileId,
          'This member does not have a copy of this file.',
          code: 'unavailable',
        ),
      );
      return;
    }
    if (fromOffset < 0 || fromOffset > FileLimits.maxFileBytes) {
      unawaited(
        _sendFileError(
          fromDeviceId,
          ecosystemId,
          fileId,
          'Invalid resume position.',
          code: 'invalid',
        ),
      );
      return;
    }
    _pendingServeKeys.add(key);
    unawaited(
      _prepareServe(key, fromDeviceId, ecosystemId, fileId, file, fromOffset),
    );
  }

  Future<void> _sendFileError(
    String peerId,
    String ecosystemId,
    String fileId,
    String message, {
    String code = 'failed',
  }) async {
    await _mesh?.send(peerId, 'fileError', {
      'ecosystemId': ecosystemId,
      'fileId': fileId,
      'code': code,
      'message': message,
    });
  }

  Future<void> _prepareServe(
    String key,
    String peerId,
    String ecosystemId,
    String fileId,
    File file,
    int fromOffset,
  ) async {
    final FileTransferService? files = _files;
    try {
      if (files == null) return;
      final int size = await file.length();
      if (fromOffset > size) {
        await _sendFileError(
          peerId,
          ecosystemId,
          fileId,
          'The resume point is past the end of the file.',
          code: 'invalid',
        );
        return;
      }
      final String sha256 = await files.sha256File(file);
      final _ServeTransfer serve = _ServeTransfer(
        key: key,
        peerId: peerId,
        ecosystemId: ecosystemId,
        fileId: fileId,
        file: file,
        offset: fromOffset,
        size: size,
        sha256: sha256,
      );
      _serves[key] = serve;
      final bool sent =
          await _mesh?.send(peerId, 'fileStart', {
            'ecosystemId': ecosystemId,
            'fileId': fileId,
            'size': size,
            'sha256': sha256,
            'offset': fromOffset,
          }) ??
          false;
      if (!sent) {
        if (identical(_serves[key], serve)) _serves.remove(key);
        return;
      }
      unawaited(_runServe(serve));
    } on Object catch (error) {
      final _ServeTransfer? active = _serves.remove(key);
      active?.cancel();
      await _sendFileError(peerId, ecosystemId, fileId, _friendlyError(error));
    } finally {
      _pendingServeKeys.remove(key);
    }
  }

  Future<void> _runServe(_ServeTransfer serve) async {
    final bool ready = await serve.ready.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => false,
    );
    if (!ready || serve.cancelled || !isConnected(serve.peerId)) {
      if (identical(_serves[serve.key], serve)) _serves.remove(serve.key);
      return;
    }
    RandomAccessFile? reader;
    try {
      reader = await serve.file.open(mode: FileMode.read);
      int offset = serve.offset;
      while (offset < serve.size) {
        if (serve.cancelled || !isConnected(serve.peerId)) return;
        await reader.setPosition(offset);
        final int remaining = serve.size - offset;
        final List<int> chunk = await reader.read(
          remaining < FileLimits.chunkBytes ? remaining : FileLimits.chunkBytes,
        );
        if (chunk.isEmpty) {
          throw const FileTransferException(
            'The shared file could not be read from this device.',
          );
        }
        final int nextOffset = offset + chunk.length;
        // Register the acknowledgement waiter before sending, so an answer
        // that arrives quickly cannot be missed.
        final Future<int> ackFuture = serve.waitForAck(
          nextOffset,
          const Duration(seconds: 30),
        );
        final bool sent =
            await _mesh?.send(serve.peerId, 'fileChunk', {
              'ecosystemId': serve.ecosystemId,
              'fileId': serve.fileId,
              'offset': offset,
              'data': base64Encode(chunk),
            }) ??
            false;
        if (!sent) {
          throw const FileTransferException('The connection closed.');
        }
        final int acked = await ackFuture;
        if (serve.cancelled) return;
        if (acked != nextOffset) {
          throw const FileTransferException(
            'The other device did not confirm the file data.',
          );
        }
        offset = nextOffset;
      }
      await _mesh?.send(serve.peerId, 'fileEnd', {
        'ecosystemId': serve.ecosystemId,
        'fileId': serve.fileId,
        'sha256': serve.sha256,
      });
    } on Object catch (error) {
      if (!serve.cancelled) {
        await _sendFileError(
          serve.peerId,
          serve.ecosystemId,
          serve.fileId,
          _friendlyError(error),
        );
      }
    } finally {
      try {
        await reader?.close();
      } on Object {
        // Already closed.
      }
      if (identical(_serves[serve.key], serve)) _serves.remove(serve.key);
    }
  }

  void _onFileReady(String fromDeviceId, IncomingFrame frame) {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    final _ServeTransfer? serve =
        _serves[_serveKey(fromDeviceId, ecosystemId, fileId)];
    if (serve != null && serve.peerId == fromDeviceId) {
      serve.completeReady(true);
    }
  }

  void _onFileAck(String fromDeviceId, IncomingFrame frame) {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    final int? offset = frame.integer('offset');
    if (ecosystemId == null || fileId == null || offset == null) return;
    final _ServeTransfer? serve =
        _serves[_serveKey(fromDeviceId, ecosystemId, fileId)];
    if (serve != null && serve.expectedAck == offset) {
      serve.completeAck(offset);
    }
  }

  void _onFileDone(String fromDeviceId, IncomingFrame frame) {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    final String key = _serveKey(fromDeviceId, ecosystemId, fileId);
    _serves.remove(key)?.cancel();
  }

  void _onFileCancel(String fromDeviceId, IncomingFrame frame) {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    final _ServeTransfer? serve =
        _serves[_serveKey(fromDeviceId, ecosystemId, fileId)];
    if (serve != null) {
      serve.cancel();
      _serves.remove(serve.key);
    }
    final _ReceiveTransfer? receive = _receives[_fileKey(ecosystemId, fileId)];
    if (receive != null && receive.providerId == fromDeviceId) {
      unawaited(
        _failActiveReceive(receive, 'The other device cancelled the transfer.'),
      );
    }
  }

  Future<void> _onFileError(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    final String message =
        frame.string('message') ??
        'The other device could not transfer the file.';
    final String key = _fileKey(ecosystemId, fileId);
    final _StartWaiter? waiter = _startWaiters[key];
    if (waiter != null && waiter.peerId == fromDeviceId) {
      if (!waiter.completer.isCompleted) {
        waiter.completer.completeError(FileTransferException(message));
      }
      return;
    }
    final _ReceiveTransfer? receive = _receives[key];
    if (receive != null && receive.providerId == fromDeviceId) {
      await _failActiveReceive(receive, message);
      return;
    }
    _onFileCancel(fromDeviceId, frame);
  }

  // ---------------------------------------------------------- inbound files

  Future<Map<String, Object?>?> _requestFileStart(
    String peerId,
    String ecosystemId,
    FileAttachment attachment,
    int fromOffset,
  ) async {
    final LanMesh? mesh = _mesh;
    if (mesh == null) return null;
    final String key = _fileKey(ecosystemId, attachment.fileId);
    final _StartWaiter waiter = _StartWaiter(peerId);
    _startWaiters[key] = waiter;
    try {
      final bool sent = await mesh.send(peerId, 'fileReq', {
        'ecosystemId': ecosystemId,
        'fileId': attachment.fileId,
        'fromOffset': fromOffset,
        'expectedSize': attachment.size,
        'expectedSha256': attachment.sha256,
      });
      if (!sent) return null;
      return await waiter.completer.future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      return null;
    } finally {
      if (identical(_startWaiters[key], waiter)) _startWaiters.remove(key);
    }
  }

  void _onFileStart(String fromDeviceId, IncomingFrame frame) {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    final _StartWaiter? waiter = _startWaiters[_fileKey(ecosystemId, fileId)];
    if (waiter == null || waiter.peerId != fromDeviceId) return;
    if (!waiter.completer.isCompleted) {
      waiter.completer.complete(Map<String, Object?>.from(frame.body));
    }
  }

  int _providerPriority(
    String peerId,
    String ecosystemId,
    FileAttachment attachment,
  ) {
    int score = 0;
    if (_peerFiles[peerId]?[ecosystemId]?.contains(attachment.fileId) == true) {
      score += 2;
    }
    if (attachment.ownerDeviceId == peerId) score += 1;
    return score;
  }

  /// Downloads one attachment from a reachable member of its ecosystem.
  ///
  /// The file metadata is looked up inside [ecosystemId] only, a partial
  /// download resumes from its last confirmed byte, and another connected
  /// member is tried when the first one cannot provide the file.
  Future<bool> downloadFile(String ecosystemId, String fileId) async {
    final FileTransferService? files = _files;
    final LanMesh? mesh = _mesh;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (files == null ||
        mesh == null ||
        ecosystem == null ||
        !ecosystem.contains(deviceId) ||
        !FileLimits.isFileId(fileId)) {
      return false;
    }
    final String key = _fileKey(ecosystemId, fileId);
    if (_receives.containsKey(key) ||
        _downloads[key]?.phase == DownloadPhase.downloading) {
      return false;
    }
    final FileAttachment? attachment = _findAttachment(ecosystemId, fileId);
    if (files.hasSharedFile(ecosystemId, fileId)) {
      _downloads[key] = DownloadState(
        ecosystemId: ecosystemId,
        fileId: fileId,
        phase: DownloadPhase.completed,
        receivedBytes: attachment?.size ?? 0,
        totalBytes: attachment?.size ?? 0,
        savedPath: _downloads[key]?.savedPath,
      );
      _notify();
      return true;
    }
    if (attachment == null) {
      _failDownload(
        ecosystemId,
        fileId,
        'This attachment does not belong to the selected ecosystem.',
      );
      return false;
    }
    final List<String> candidates =
        [
          for (final EcosystemMember member in ecosystem.members)
            if (member.deviceId != deviceId && isConnected(member.deviceId))
              member.deviceId,
        ]..sort((String a, String b) {
          return _providerPriority(
            b,
            ecosystemId,
            attachment,
          ).compareTo(_providerPriority(a, ecosystemId, attachment));
        });
    if (candidates.isEmpty) {
      _failDownload(
        ecosystemId,
        fileId,
        'No other member is connected. Connect a member that has the file, then try again.',
      );
      return false;
    }
    final int offset = files.partialLength(ecosystemId, fileId);
    _downloads[key] = DownloadState(
      ecosystemId: ecosystemId,
      fileId: fileId,
      phase: DownloadPhase.downloading,
      receivedBytes: offset,
      totalBytes: attachment.size,
    );
    _notify();
    String? lastError;
    for (final String peerId in candidates) {
      if (!isConnected(peerId)) continue;
      try {
        final Map<String, Object?>? start = await _requestFileStart(
          peerId,
          ecosystemId,
          attachment,
          offset,
        );
        if (start == null) {
          lastError ??= 'The connected member did not answer.';
          continue;
        }
        final int? size = (start['size'] as num?)?.toInt();
        final String? sha256 = start['sha256'] as String?;
        final int? startOffset = (start['offset'] as num?)?.toInt();
        if (size != attachment.size ||
            sha256 != attachment.sha256 ||
            startOffset == null) {
          await mesh.send(peerId, 'fileCancel', {
            'ecosystemId': ecosystemId,
            'fileId': fileId,
          });
          lastError = 'A member offered a different copy of the file.';
          continue;
        }
        int useOffset = startOffset;
        if (useOffset != offset) {
          if (useOffset == 0) {
            await files.discardPartial(ecosystemId, fileId);
          } else {
            await mesh.send(peerId, 'fileCancel', {
              'ecosystemId': ecosystemId,
              'fileId': fileId,
            });
            lastError = 'The member could not resume the partial download.';
            continue;
          }
        }
        final ReceiveSession session = await files.beginReceive(
          ecosystemId: ecosystemId,
          attachment: attachment,
          offset: useOffset,
        );
        _receives[key] = _ReceiveTransfer(
          ecosystemId: ecosystemId,
          fileId: fileId,
          key: key,
          providerId: peerId,
          attachment: attachment,
          session: session,
          lastNotified: DateTime.now(),
        );
        _downloads[key] = DownloadState(
          ecosystemId: ecosystemId,
          fileId: fileId,
          phase: DownloadPhase.downloading,
          receivedBytes: useOffset,
          totalBytes: attachment.size,
        );
        _notify();
        await mesh.send(peerId, 'fileReady', {
          'ecosystemId': ecosystemId,
          'fileId': fileId,
          'offset': useOffset,
        });
        return true;
      } on Object catch (error) {
        lastError = _friendlyError(error);
        await mesh.send(peerId, 'fileCancel', {
          'ecosystemId': ecosystemId,
          'fileId': fileId,
        });
      }
    }
    _failDownload(
      ecosystemId,
      fileId,
      lastError ?? 'No connected member has a copy of this file.',
    );
    return false;
  }

  Future<void> _onFileChunk(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    final int? offset = frame.integer('offset');
    final String? data = frame.string('data');
    if (ecosystemId == null || fileId == null) return;
    final String key = _fileKey(ecosystemId, fileId);
    final _ReceiveTransfer? receive = _receives[key];
    if (receive == null ||
        receive.providerId != fromDeviceId ||
        receive.ecosystemId != ecosystemId ||
        receive.fileId != fileId) {
      return;
    }
    final FileTransferService? files = _files;
    if (files == null || offset == null || data == null) {
      await _failActiveReceive(
        receive,
        'The sender sent invalid file data.',
        notifyPeer: true,
        removePartial: true,
      );
      return;
    }
    try {
      final Uint8List bytes = base64Decode(data);
      if (bytes.length > FileLimits.chunkBytes) {
        throw const FileTransferException('The sender sent too much data.');
      }
      await files.writeChunk(receive.session, offset, bytes);
    } on Object catch (error) {
      await _failActiveReceive(
        receive,
        _friendlyError(error),
        notifyPeer: true,
        removePartial: true,
      );
      return;
    }
    final DownloadState current =
        _downloads[key] ??
        DownloadState(
          ecosystemId: ecosystemId,
          fileId: fileId,
          phase: DownloadPhase.downloading,
          totalBytes: receive.attachment.size,
        );
    _downloads[key] = current.copyWith(
      phase: DownloadPhase.downloading,
      receivedBytes: receive.session.written,
      totalBytes: receive.attachment.size,
    );
    final DateTime now = DateTime.now();
    if (now.difference(receive.lastNotified) >=
            const Duration(milliseconds: 120) ||
        receive.session.written >= receive.session.expectedSize) {
      receive.lastNotified = now;
      _notify();
    }
    await _mesh?.send(fromDeviceId, 'fileAck', {
      'ecosystemId': ecosystemId,
      'fileId': fileId,
      'offset': receive.session.written,
    });
  }

  Future<void> _onFileEnd(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    final String? fileId = frame.string('fileId');
    if (ecosystemId == null || fileId == null) return;
    final String key = _fileKey(ecosystemId, fileId);
    final _ReceiveTransfer? receive = _receives[key];
    if (receive == null ||
        receive.providerId != fromDeviceId ||
        receive.ecosystemId != ecosystemId ||
        receive.fileId != fileId) {
      return;
    }
    final FileTransferService? files = _files;
    if (files == null || frame.string('sha256') != receive.attachment.sha256) {
      await _failActiveReceive(
        receive,
        'The received file did not match its metadata.',
        notifyPeer: true,
        removePartial: true,
      );
      return;
    }
    _receives.remove(key);
    try {
      final StoredFile stored = await files.finishReceive(
        receive.session,
        name: receive.attachment.name,
        mimeType: receive.attachment.mimeType,
      );
      final File saved = await files.exportDownload(
        ecosystemId: ecosystemId,
        fileName: stored.name,
        source: stored.file,
      );
      _downloads[key] = DownloadState(
        ecosystemId: ecosystemId,
        fileId: fileId,
        phase: DownloadPhase.completed,
        receivedBytes: stored.size,
        totalBytes: stored.size,
        savedPath: saved.path,
      );
      _notice = '${stored.name} was saved to ${saved.path}';
      _notify();
      await _mesh?.send(fromDeviceId, 'fileDone', {
        'ecosystemId': ecosystemId,
        'fileId': fileId,
      });
      await _announceFileToEcosystem(ecosystemId);
    } on Object catch (error) {
      _downloads[key] = DownloadState(
        ecosystemId: ecosystemId,
        fileId: fileId,
        phase: DownloadPhase.failed,
        receivedBytes: receive.session.written,
        totalBytes: receive.attachment.size,
        error: _friendlyError(error),
      );
      _notice = _friendlyError(error);
      _notify();
      await _sendFileError(
        fromDeviceId,
        ecosystemId,
        fileId,
        'The file could not be saved on the receiving device.',
      );
    }
  }

  Future<void> _failActiveReceive(
    _ReceiveTransfer receive,
    String message, {
    bool notifyPeer = false,
    bool removePartial = false,
  }) async {
    if (!identical(_receives[receive.key], receive)) return;
    _receives.remove(receive.key);
    try {
      await _files?.abortReceive(receive.session, removePartial: removePartial);
    } on Object {
      // The partial file was already removed or is locked.
    }
    if (notifyPeer) {
      await _sendFileError(
        receive.providerId,
        receive.ecosystemId,
        receive.fileId,
        message,
      );
    }
    _downloads[receive.key] = DownloadState(
      ecosystemId: receive.ecosystemId,
      fileId: receive.fileId,
      phase: DownloadPhase.failed,
      receivedBytes: receive.session.written,
      totalBytes: receive.attachment.size,
      error: message,
    );
    _notice = message;
    _notify();
  }

  /// Cancels an active download and removes its incomplete temporary file.
  Future<void> cancelDownload(String ecosystemId, String fileId) async {
    final String key = _fileKey(ecosystemId, fileId);
    final _ReceiveTransfer? receive = _receives.remove(key);
    if (receive == null) return;
    try {
      await _files?.abortReceive(receive.session, removePartial: true);
    } on Object {
      // Best effort on the temporary file.
    }
    await _mesh?.send(receive.providerId, 'fileCancel', {
      'ecosystemId': ecosystemId,
      'fileId': fileId,
    });
    _downloads[key] = DownloadState(
      ecosystemId: ecosystemId,
      fileId: fileId,
      phase: DownloadPhase.failed,
      receivedBytes: 0,
      totalBytes: receive.attachment.size,
      error: 'Download cancelled.',
    );
    _notify();
  }

  void _onPeerDisconnected(String peerId) {
    _peerFiles.remove(peerId);
    final List<String> serveKeys = [
      for (final _ServeTransfer serve in _serves.values)
        if (serve.peerId == peerId) serve.key,
    ];
    for (final String key in serveKeys) {
      final _ServeTransfer? serve = _serves.remove(key);
      serve?.cancel();
    }
    final List<_ReceiveTransfer> receives = [
      for (final _ReceiveTransfer receive in _receives.values)
        if (receive.providerId == peerId) receive,
    ];
    for (final _ReceiveTransfer receive in receives) {
      _receives.remove(receive.key);
      unawaited(_abortReceiveOnDisconnect(receive));
    }
    for (final _StartWaiter waiter in _startWaiters.values) {
      if (waiter.peerId == peerId && !waiter.completer.isCompleted) {
        waiter.completer.complete(null);
      }
    }
  }

  Future<void> _abortReceiveOnDisconnect(_ReceiveTransfer receive) async {
    try {
      // Keep the verified part of the file so a retry can resume it.
      await _files?.abortReceive(receive.session, removePartial: false);
    } on Object {
      // The temp file is cleaned up by the next transfer or cancellation.
    }
    _downloads[receive.key] = DownloadState(
      ecosystemId: receive.ecosystemId,
      fileId: receive.fileId,
      phase: DownloadPhase.failed,
      receivedBytes: receive.session.written,
      totalBytes: receive.attachment.size,
      error: 'The other device disconnected. Reconnect, then retry to resume the download.',
    );
    _notify();
  }

  // ------------------------------------------------------- Android sharing

  Future<void> _listenForIncomingShares() async {
    if (!_incomingShareListener) {
      IncomingShareService.listen(_addIncomingShares);
      _incomingShareListener = true;
    }
    final List<IncomingShareFile> pending =
        await IncomingShareService.consumePending();
    if (pending.isNotEmpty) _addIncomingShares(pending);
  }

  void _addIncomingShares(List<IncomingShareFile> files) {
    if (_disposed) return;
    bool changed = false;
    for (final IncomingShareFile file in files) {
      if (_pendingShares.any(
        (IncomingShareFile item) => item.path == file.path,
      )) {
        continue;
      }
      _pendingShares.add(file);
      changed = true;
    }
    if (changed) _notify();
  }

  /// Shares the files received from Android into the chosen ecosystem, then
  /// removes the temporary copies made by the native share receiver.
  Future<bool> shareIncomingFilesTo(String ecosystemId) async {
    final List<IncomingShareFile> files = List<IncomingShareFile>.of(
      _pendingShares,
    );
    if (files.isEmpty) return false;
    final List<IncomingShareFile> failed = [];
    for (final IncomingShareFile file in files) {
      final bool shared = await shareFile(
        ecosystemId,
        file.path,
        displayName: file.name,
        mimeType: file.mimeType,
      );
      if (shared) {
        try {
          final File copied = File(file.path);
          if (await copied.exists()) await copied.delete();
        } on FileSystemException {
          // Cache cleanup is best effort.
        }
      } else {
        failed.add(file);
      }
    }
    // Remove the entries handled by this call; failed files stay for a retry
    // and files that arrived meanwhile are untouched.
    _pendingShares.removeWhere((IncomingShareFile item) {
      final bool processed = files.any(
        (IncomingShareFile file) => file.path == item.path,
      );
      final bool stayed = failed.any(
        (IncomingShareFile file) => file.path == item.path,
      );
      return processed && !stayed;
    });
    if (failed.isNotEmpty) {
      _notice = '${failed.length} file(s) could not be shared.';
    }
    _notify();
    return failed.isEmpty;
  }

  /// Drops pending shared files without posting them in any ecosystem.
  void dismissIncomingShares() {
    final List<IncomingShareFile> files = List<IncomingShareFile>.of(
      _pendingShares,
    );
    _pendingShares.clear();
    _notify();
    for (final IncomingShareFile file in files) {
      try {
        final File copied = File(file.path);
        if (copied.existsSync()) copied.deleteSync();
      } on FileSystemException {
        // Cache cleanup is best effort.
      }
    }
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

    await _sendFileHaveTo(peerId);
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
        case 'fileHave':
          _onFileHave(fromDeviceId, frame);
        case 'fileReq':
          _onFileReq(fromDeviceId, frame);
        case 'fileStart':
          _onFileStart(fromDeviceId, frame);
        case 'fileReady':
          _onFileReady(fromDeviceId, frame);
        case 'fileAck':
          _onFileAck(fromDeviceId, frame);
        case 'fileDone':
          _onFileDone(fromDeviceId, frame);
        case 'fileChunk':
          await _onFileChunk(fromDeviceId, frame);
        case 'fileEnd':
          await _onFileEnd(fromDeviceId, frame);
        case 'fileCancel':
          _onFileCancel(fromDeviceId, frame);
        case 'fileError':
          await _onFileError(fromDeviceId, frame);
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
    if (messageId == null || ecosystemId == null) return;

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

    // Text messages are unchanged. File messages must carry valid attachment
    // metadata; anything malformed is rejected before it is stored.
    final String rawKind = frame.string('kind') ?? MessageKind.text.name;
    final FileAttachment? attachment;
    final String body;
    if (rawKind == MessageKind.file.name) {
      attachment = FileAttachment.tryParse(frame.objectMap('attachment'));
      if (attachment == null) return;
      body = attachment.name;
    } else if (rawKind == MessageKind.text.name) {
      final String? text = frame.string('body');
      if (text == null) return;
      attachment = null;
      body = text;
    } else {
      // Unknown future message kinds are ignored, never stored as text.
      return;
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
        kind: attachment != null ? MessageKind.file : MessageKind.text,
        attachment: attachment,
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
    if (message.attachment != null) 'attachment': message.attachment!.toJson(),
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
    if (deleteHistory) {
      await _repository?.deleteMessages(ecosystemId);
      try {
        await _files?.deleteEcosystemData(ecosystemId);
      } on Object catch (error) {
        _notice = 'Some shared files could not be removed: $error';
      }
    }
    _downloads.removeWhere(
      (_, DownloadState state) => state.ecosystemId == ecosystemId,
    );
    for (final Map<String, Set<String>> map in _peerFiles.values) {
      map.remove(ecosystemId);
    }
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
    _resetFileTransfers();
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

/// Waits for one `fileStart` reply from a specific provider.
class _StartWaiter {
  _StartWaiter(this.peerId);

  final String peerId;
  final Completer<Map<String, Object?>?> completer =
      Completer<Map<String, Object?>?>();
}

/// One incoming file transfer on the receiving device.
class _ReceiveTransfer {
  _ReceiveTransfer({
    required this.ecosystemId,
    required this.fileId,
    required this.key,
    required this.providerId,
    required this.attachment,
    required this.session,
    required this.lastNotified,
  });

  final String ecosystemId;
  final String fileId;
  final String key;
  final String providerId;
  final FileAttachment attachment;
  final ReceiveSession session;
  DateTime lastNotified;
}

/// One outgoing file stream on the sending device.
class _ServeTransfer {
  _ServeTransfer({
    required this.key,
    required this.peerId,
    required this.ecosystemId,
    required this.fileId,
    required this.file,
    required this.offset,
    required this.size,
    required this.sha256,
  });

  final String key;
  final String peerId;
  final String ecosystemId;
  final String fileId;
  final File file;
  final int offset;
  final int size;
  final String sha256;

  final Completer<bool> ready = Completer<bool>();
  Completer<int>? _ack;
  bool cancelled = false;
  int expectedAck = 0;

  void completeReady(bool value) {
    if (!ready.isCompleted) ready.complete(value);
  }

  Future<int> waitForAck(int nextOffset, Duration timeout) async {
    expectedAck = nextOffset;
    final Completer<int> completer = Completer<int>();
    _ack = completer;
    try {
      return await completer.future.timeout(timeout, onTimeout: () => -1);
    } finally {
      if (identical(_ack, completer)) _ack = null;
    }
  }

  void completeAck(int offset) {
    final Completer<int>? ack = _ack;
    if (ack != null && !ack.isCompleted) ack.complete(offset);
  }

  void cancel() {
    cancelled = true;
    completeReady(false);
    final Completer<int>? ack = _ack;
    if (ack != null && !ack.isCompleted) ack.complete(-1);
  }
}
