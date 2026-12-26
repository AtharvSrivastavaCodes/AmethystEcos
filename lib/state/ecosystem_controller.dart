import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../core/platform/app_platform.dart';
import '../data/files/file_open_service.dart';
import '../data/files/file_transfer_service.dart';
import '../data/files/incoming_share.dart';
import '../data/notifications/background_service.dart';
import '../data/notifications/notification_engine.dart';
import '../data/notifications/notification_service.dart';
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
    this.notificationEngine,
  });

  final Directory? storageDirectory;
  final MeshBuilder? meshBuilder;
  final bool enableMesh;

  /// Override for secure key storage. Production uses the OS key store.
  final SecretStore? secretStore;

  /// Optional notification engine override for tests. Production creates the
  /// default engine that delivers through [NotificationService].
  final NotificationEngine? notificationEngine;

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
  // Receipt frames that were already forwarded, so mesh loops stop.
  final Set<String> _seenReceiptIds = {};
  final List<String> _receiptOrder = [];
  // Throttles known-device writes during repeated discovery beacons.
  final Map<String, String> _knownDeviceSignatures = {};
  final Map<String, DateTime> _knownDeviceSavedAt = {};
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
  bool _notificationListener = false;
  bool _backgroundListener = false;
  NotificationEngine? _engine;
  bool _appForeground = true;
  bool _exiting = false;
  DateTime _startedAt = DateTime.now();

  // Files opened automatically after their download completes.
  final Map<String, Completer<String?>> _downloadWaiters = {};
  // Last saved Downloads path per ecosystem|file, persisted across restarts.
  final Map<String, String> _downloadPaths = {};

  // Devices the user removed from this app. They stay blocked across restarts.
  final Set<String> _removedDevices = {};

  // In-app toast and deduplication for notification events.
  AppNotification? _bannerNotification;
  Timer? _bannerTimer;
  Map<String, Object?>? _pendingRoute;

  bool _ready = false;
  bool _initializing = false;
  bool _disposed = false;
  bool _scanning = false;
  String? _error;
  String? _notice;
  bool _autoScan = true;
  bool _motionEnabled = true;
  bool _notificationsEnabled = false;
  final Map<NotificationCategory, bool> _notificationCategories = {
    for (final NotificationCategory category in NotificationCategory.values)
      category: true,
  };
  NotificationPermission _notificationPermission =
      NotificationPermission.unknown;
  bool _backgroundAutoStart = false;
  bool _backgroundPreferenceDone = false;
  BackgroundStatus _backgroundStatus = const BackgroundStatus();
  bool _onboarded = false;
  bool _welcomed = false;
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
  bool notificationCategoryEnabled(NotificationCategory category) =>
      _notificationCategories[category] ?? true;
  NotificationPermission get notificationPermission => _notificationPermission;
  bool get notificationBlockedBySystem =>
      _notificationPermission == NotificationPermission.denied ||
      _notificationPermission == NotificationPermission.unavailable;

  /// Automatic startup preference (Linux/Windows log-in, Android service).
  bool get backgroundAutoStart => _backgroundAutoStart;
  bool get backgroundPreferenceDone => _backgroundPreferenceDone;
  BackgroundStatus get backgroundStatus => _backgroundStatus;

  /// True on first launch (or for existing users after an upgrade) until the
  /// background preference has been chosen once.
  bool get needsBackgroundChoice =>
      _ready && _error == null && _onboarded && !_backgroundPreferenceDone;
  NetworkSnapshot? get network => _network;

  /// True on first launch until the user confirms a device display name.
  bool get needsOnboarding => _ready && _error == null && !_onboarded;

  /// True on first launch until the opening welcome was shown or skipped.
  /// Existing users who already finished onboarding keep their saved state.
  bool get needsWelcome =>
      _ready && _error == null && !_onboarded && !_welcomed;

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

  /// Where verified downloads are saved on this device (the system Downloads
  /// directory on production builds).
  String? get downloadsPath => _files?.downloadRoot.path;

  /// The toast currently shown inside the app, or null.
  AppNotification? get bannerNotification => _bannerNotification;

  bool isDeviceRemoved(String id) => _removedDevices.contains(id);

  /// Returns and clears a navigation request created by a notification click.
  Map<String, Object?>? takePendingRoute() {
    final Map<String, Object?>? route = _pendingRoute;
    _pendingRoute = null;
    return route;
  }

  // ------------------------------------------------------------ lifecycle

  static const Duration _shutdownTimeout = Duration(seconds: 3);

  Future<void> _resetRuntimeState() async {
    _invitationTimer?.cancel();
    _invitationTimer = null;
    _bannerTimer?.cancel();
    _bannerTimer = null;
    _bannerNotification = null;
    _pendingRoute = null;
    for (final Completer<String?> waiter in _downloadWaiters.values) {
      if (!waiter.isCompleted) waiter.complete(null);
    }
    _downloadWaiters.clear();
    _downloadPaths.clear();
    _removedDevices.clear();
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
    _seenReceiptIds.clear();
    _receiptOrder.clear();
    _knownDeviceSignatures.clear();
    _knownDeviceSavedAt.clear();
    _indexFutures.clear();
    _autoScan = true;
    _motionEnabled = true;
    _notificationsEnabled = false;
    for (final NotificationCategory category in NotificationCategory.values) {
      _notificationCategories[category] = true;
    }
    _notificationPermission = NotificationPermission.unknown;
    _backgroundAutoStart = false;
    _backgroundPreferenceDone = false;
    _backgroundStatus = const BackgroundStatus();
    _appForeground = true;
    _exiting = false;
    _engine?.dispose();
    if (notificationEngine == null) _engine = null;
    _onboarded = false;
    _welcomed = false;
    _lastEcosystemId = null;
    _scanning = false;
    _notice = null;
    _error = null;
  }

  /// Stops active file work without deleting verified shared files.
  void _resetFileTransfers() {
    final FileTransferService? files = _files;
    for (final _ReceiveTransfer receive in _receives.values) {
      unawaited(_abortReceiveQuietly(receive, files));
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

  Future<void> _abortReceiveQuietly(
    _ReceiveTransfer receive,
    FileTransferService? files,
  ) async {
    try {
      await files?.abortReceive(receive.session, removePartial: false);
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
      _backgroundAutoStart =
          state.settings['backgroundAutoStart'] as bool? ?? false;
      _backgroundPreferenceDone =
          state.settings['backgroundPreferenceDone'] as bool? ?? false;
      final Object? categoriesRaw = state.settings['notificationCategories'];
      if (categoriesRaw is Map) {
        for (final NotificationCategory category
            in NotificationCategory.values) {
          final Object? value = categoriesRaw[category.name];
          if (value is bool) _notificationCategories[category] = value;
        }
      }
      _onboarded = state.settings['onboarded'] as bool? ?? false;
      _welcomed = state.settings['welcomed'] as bool? ?? false;
      final Object? removedRaw = state.settings['removedDevices'];
      if (removedRaw is List) {
        for (final Object? item in removedRaw) {
          if (item is String && item.isNotEmpty) _removedDevices.add(item);
        }
      }
      final Object? downloadPathsRaw = state.settings['downloadPaths'];
      if (downloadPathsRaw is Map) {
        for (final MapEntry<Object?, Object?> entry
            in downloadPathsRaw.entries) {
          if (entry.key is String && entry.value is String) {
            _downloadPaths[entry.key! as String] = entry.value! as String;
          }
        }
      }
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
      // Restore unread badges from stored messages so a restart keeps them.
      for (final Ecosystem ecosystem in _ecosystems.values) {
        if (!ecosystem.contains(deviceId)) continue;
        final int unread = await repository.unreadCount(ecosystem.id, deviceId);
        if (unread > 0) _unread[ecosystem.id] = unread;
      }
      _network = await NetworkInfoService.snapshot();

      _pruneExpiredInvitations(notify: false);

      if (enableMesh && !kIsWeb) {
        final LanMesh mesh =
            meshBuilder?.call(identity) ?? LanMesh(identity: identity);
        mesh.setBlockedDevices(_removedDevices);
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
      if (!kIsWeb) {
        _listenForNotificationRoutes();
        _listenForBackgroundRequests();
        await _loadPlatformStatus();
        if (Platform.isAndroid && _backgroundAutoStart) {
          unawaited(BackgroundService.setBackgroundService(true));
        }
        _updateTrayStatus();
      }
      _invitationTimer = Timer.periodic(
        const Duration(seconds: 45),
        (_) => _pruneExpiredInvitations(),
      );
      _startedAt = DateTime.now();
      _configureEngine();
      _ready = true;
    } on Object catch (error) {
      await _resetRuntimeState();
      _error = 'Could not start Amethyst Ecos: $error';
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
    final bool becameActive = active && !_appForeground;
    _appForeground = active;
    _configureEngine();
    // Background execution keeps the network engine alive: hiding the window
    // on desktop or moving the app to the background on Android must not stop
    // discovery, connections, listeners or event processing.
    await _mesh?.setActive(true);
    if (active) {
      // Returning to a table that stayed open while the app was in the
      // background must reconcile unread messages and send read receipts.
      for (final String ecosystemId in _visibleTables.toList()) {
        await _markVisibleMessagesRead(ecosystemId);
      }
    }
    if (becameActive && !kIsWeb) {
      unawaited(refreshNetwork());
      _mesh?.scan();
      unawaited(refreshBackgroundStatus());
    }
    _notify();
  }

  /// Refreshes the native background state (tray, autostart, Android service).
  Future<void> refreshBackgroundStatus() async {
    if (kIsWeb) return;
    _backgroundStatus = await BackgroundService.status();
    if (!_disposed) _notify();
  }

  /// Refreshes the operating-system notification permission without prompting.
  Future<void> refreshNotificationPermission() async {
    if (kIsWeb) return;
    _notificationPermission = await NotificationService.permissionStatus();
    _configureEngine();
    if (!_disposed) _notify();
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
      // Only the creator may advance the membership revision. A regular
      // member's rename keeps the revision so it cannot block later
      // creator membership changes.
      final Ecosystem next = ecosystem.withMembership(
        List<EcosystemMember>.unmodifiable(members),
        revision: ecosystem.createdBy == deviceId
            ? ecosystem.revision + 1
            : ecosystem.revision,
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
  /// the existing device ID and keys. When [backgroundMode] is given, the
  /// background preference is saved in the same step.
  Future<bool> completeOnboarding(String name, {bool? backgroundMode}) async {
    final String trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    final bool renamed = await renameDevice(trimmed);
    if (!renamed) return false;
    _onboarded = true;
    _backgroundPreferenceDone = true;
    if (backgroundMode != null) _backgroundAutoStart = backgroundMode;
    _persist();
    _notify();
    if (backgroundMode != null) {
      await _applyBackgroundPreference(requestPermission: backgroundMode);
    }
    return true;
  }

  /// Saves the first-launch background choice once and applies it.
  Future<void> completeBackgroundPreference(bool enabled) async {
    _backgroundPreferenceDone = true;
    _backgroundAutoStart = enabled;
    _persist();
    _notify();
    await _applyBackgroundPreference(requestPermission: enabled);
  }

  /// Changes the automatic-startup preference later from Settings.
  Future<void> setBackgroundAutoStart(bool value) async {
    _backgroundPreferenceDone = true;
    final bool changed = _backgroundAutoStart != value;
    _backgroundAutoStart = value;
    _persist();
    _notify();
    if (changed) await _applyBackgroundPreference(requestPermission: value);
  }

  /// Applies the stored background preference to the operating system.
  ///
  /// Desktop platforms only register or remove automatic startup: closing the
  /// window always keeps a manually launched app running in the background.
  /// Android starts or stops the optional foreground service.
  Future<void> _applyBackgroundPreference({
    bool requestPermission = false,
  }) async {
    if (kIsWeb) return;
    try {
      if (Platform.isAndroid) {
        final bool ok = await BackgroundService.setBackgroundService(
          _backgroundAutoStart,
        );
        if (!ok && _backgroundAutoStart) {
          _notice =
              'Android did not allow the background service. The app still '
              'receives events while it is open or recently used.';
        }
      } else {
        await BackgroundService.setAutoStart(_backgroundAutoStart);
      }
    } on Object {
      // Platform support is optional; never crash on a missing channel.
    }
    if (requestPermission) {
      await _requestNotificationPermission();
    }
    _backgroundStatus = await BackgroundService.status();
    if (!_disposed) {
      _configureEngine();
      _notify();
    }
  }

  Future<void> _listenForBackgroundRequests() async {
    if (_backgroundListener) return;
    _backgroundListener = true;
    BackgroundService.listenExitRequested(_handleExitRequested);
  }

  /// Tray **Exit**: flush local state, then let the native runner terminate.
  Future<void> _handleExitRequested() async {
    if (_exiting) return;
    _exiting = true;
    try {
      await _saveChain.timeout(_shutdownTimeout);
    } on Object {
      // A slow save must not block the explicit exit.
    }
    await BackgroundService.quit();
  }

  Future<void> _loadPlatformStatus() async {
    try {
      _notificationPermission = await NotificationService.permissionStatus();
      _backgroundStatus = await BackgroundService.status();
    } on Object {
      // Missing platform channel in tests and on unsupported targets.
    }
    _configureEngine();
  }

  void _updateTrayStatus() {
    if (kIsWeb) return;
    final int online = onlineCount;
    final int total = devices.length;
    final String text = total <= 1
        ? 'No other devices online'
        : '$online of $total devices online';
    unawaited(BackgroundService.updateStatus(text));
  }

  /// Marks the opening welcome as done so it is not shown on every launch.
  void completeWelcome() {
    if (_welcomed) return;
    _welcomed = true;
    _persist();
    _notify();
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
        if (_removedDevices.contains(peer.id)) return;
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
        _rememberKnownDevice(device);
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
        _updateTrayStatus();
        _notify();
      case MeshPeerConnected(:final EcosystemDevice device):
        if (_removedDevices.contains(device.id)) {
          _mesh?.blockDevice(device.id);
          return;
        }
        _peers[device.id] = device.copyWith(lastSeen: DateTime.now());
        final EcosystemDevice connected = _peers[device.id]!;
        _peerFiles[device.id] = {};
        _rememberKnownDevice(connected);
        unawaited(_syncWithPeer(device.id));
        _notifyDevicePresence(device.id, connected: true, name: connected.name);
        _updateTrayStatus();
        _notify();
      case MeshPeerDisconnected(:final String deviceId):
        _notifyDevicePresence(
          deviceId,
          connected: false,
          name: _peers[deviceId]?.name ?? 'A device',
        );
        _onPeerDisconnected(deviceId);
        _updateTrayStatus();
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

  /// Persists a discovered device only when its metadata changed or at most
  /// once per minute, instead of on every beacon (PERF-001).
  void _rememberKnownDevice(EcosystemDevice device) {
    final AppRepository? repository = _repository;
    if (repository == null) return;
    final String signature =
        '${device.name}|${device.platform.storageKey}|${device.osVersion}|'
        '${device.publicKeyBase64}|${device.ipAddress}|${device.port}';
    final DateTime now = DateTime.now();
    final String? previous = _knownDeviceSignatures[device.id];
    final DateTime? last = _knownDeviceSavedAt[device.id];
    if (previous == signature &&
        last != null &&
        now.difference(last) < const Duration(seconds: 60)) {
      return;
    }
    _knownDeviceSignatures[device.id] = signature;
    _knownDeviceSavedAt[device.id] = now;
    unawaited(repository.upsertKnownDevice(device));
  }

  /// Raises a device activity notification only for devices that belong to
  /// one of this device's ecosystems. Presence flapping is collapsed by the
  /// engine cooldown so a temporary Wi-Fi drop does not spam the user.
  void _notifyDevicePresence(
    String peerId, {
    required bool connected,
    required String name,
  }) {
    if (_disposed || peerId == deviceId) return;
    final bool relevant = _ecosystems.values.any(
      (Ecosystem ecosystem) =>
          ecosystem.contains(deviceId) && ecosystem.contains(peerId),
    );
    if (!relevant) return;
    // Skip the initial connect burst right after startup.
    if (connected &&
        DateTime.now().difference(_startedAt) < const Duration(seconds: 15)) {
      return;
    }
    _notifyEvent(
      AppNotification(
        key: 'device:$peerId:${connected ? 'online' : 'offline'}',
        title: connected ? 'Device connected' : 'Device unavailable',
        body: connected
            ? '$name connected'
            : '$name disconnected from the local network',
        target: NotificationTarget.devices,
        category: NotificationCategory.devices,
        unique: false,
        cooldown: const Duration(seconds: 30),
      ),
    );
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
    await _reconcileReceiptStates(ecosystemId);
    _persist();
    _notify();

    await _mesh?.send(memberId, 'removed', {'ecosystemId': ecosystemId});
    await _broadcastMembership(updated);
  }

  /// Removes a device from this app's device list and revokes its trust.
  ///
  /// Scope: this forgets the device from this app's connections. The active
  /// session is closed and the device is blocked from reconnecting with old
  /// credentials. Ecosystems created by this device also remove it as a
  /// member, which is announced to the remaining members. Ecosystems created
  /// by another device keep their history untouched; the removed device simply
  /// cannot reconnect to this app. This device itself cannot be removed.
  Future<bool> removeDevice(String targetDeviceId) async {
    if (targetDeviceId.isEmpty || targetDeviceId == deviceId) return false;
    final bool present =
        _peers.containsKey(targetDeviceId) ||
        _ecosystems.values.any(
          (Ecosystem ecosystem) => ecosystem.contains(targetDeviceId),
        );
    if (!present) return false;
    _removedDevices.add(targetDeviceId);
    _peers.remove(targetDeviceId);
    _peerFiles.remove(targetDeviceId);
    _mesh?.blockDevice(targetDeviceId);
    try {
      await _repository?.removeKnownDevice(targetDeviceId);
    } on Object {
      // The in-memory block still applies; the row is pruned later.
    }
    _invitations.removeWhere(
      (Invitation invitation) => invitation.isIncoming
          ? invitation.fromDeviceId == targetDeviceId
          : invitation.toDeviceId == targetDeviceId,
    );
    bool changed = true;
    for (final Ecosystem ecosystem in List<Ecosystem>.of(_ecosystems.values)) {
      if (ecosystem.createdBy != deviceId ||
          !ecosystem.contains(deviceId) ||
          !ecosystem.contains(targetDeviceId)) {
        continue;
      }
      final Ecosystem updated = ecosystem.withMembership(
        List<EcosystemMember>.unmodifiable(
          ecosystem.members.where(
            (EcosystemMember member) => member.deviceId != targetDeviceId,
          ),
        ),
      );
      _ecosystems[ecosystem.id] = updated;
      await _reconcileReceiptStates(ecosystem.id);
      await _broadcastMembership(updated);
    }
    _persist();
    _notify();
    return changed;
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
      if (_appForeground) {
        markRead(ecosystemId);
        unawaited(_markVisibleMessagesRead(ecosystemId));
      }
    } else {
      _visibleTables.remove(ecosystemId);
    }
  }

  Future<void> openTable(String ecosystemId) async {
    if (_appForeground) _unread[ecosystemId] = 0;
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
    await _reconcileReceiptStates(ecosystemId);
    _notify();
    if (_visibleTables.contains(ecosystemId)) {
      await _markVisibleMessagesRead(ecosystemId);
    }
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
    if (_visibleTables.contains(ecosystemId)) {
      await _markVisibleMessagesRead(ecosystemId);
    }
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

  Future<String> _signMessage({
    required String messageId,
    required String ecosystemId,
    required String senderId,
    required int seq,
    required int sentAt,
    required String kind,
    required String body,
    Map<String, Object?>? attachment,
  }) async {
    final LocalIdentity? identity = _identity;
    if (identity == null) return '';
    try {
      return await identity.crypto.sign(
        Wire.canonicalMessage(
          messageId: messageId,
          ecosystemId: ecosystemId,
          senderId: senderId,
          seq: seq,
          sentAt: sentAt,
          kind: kind,
          body: body,
          attachment: attachment,
        ),
      );
    } on Object {
      return '';
    }
  }

  String? _publicKeyBase64For(String deviceId) {
    if (deviceId == this.deviceId) return _identity?.publicKeyBase64;
    return _peers[deviceId]?.publicKeyBase64;
  }

  /// Resolves the author's public key from known peers or from the key carried
  /// in a signed frame, always checking that its fingerprint equals the device
  /// ID (so a relay cannot substitute a key for another member).
  Future<Uint8List?> _authorKey(String deviceId, String? carriedBase64) async {
    final String? known = _peers[deviceId]?.publicKeyBase64;
    if (known != null && carriedBase64 != null && known != carriedBase64) {
      return null;
    }
    final String? raw = known ?? carriedBase64;
    if (raw == null || raw.isEmpty) return null;
    try {
      final List<int> bytes = base64Decode(raw);
      if (bytes.length != 32) return null;
      if (await DeviceCrypto.fingerprint(bytes) != deviceId) return null;
      return Uint8List.fromList(bytes);
    } on Object {
      return null;
    }
  }

  Future<void> sendMessage(String ecosystemId, String text) async {
    final String body = text.trim();
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (body.isEmpty || ecosystem == null || !ecosystem.contains(deviceId)) {
      return;
    }

    await _ensureIndex(ecosystemId);
    final List<String> recipients = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    final String messageId = 'msg_${Wire.randomNonce(10)}';
    final DateTime now = DateTime.now();
    final int seq = _nextSequence(ecosystemId, deviceId);
    final String originSig = await _signMessage(
      messageId: messageId,
      ecosystemId: ecosystemId,
      senderId: deviceId,
      seq: seq,
      sentAt: now.millisecondsSinceEpoch,
      kind: MessageKind.text.name,
      body: body,
    );
    final ChatMessage message = ChatMessage(
      id: messageId,
      ecosystemId: ecosystemId,
      senderId: deviceId,
      senderName: deviceName,
      createdAt: now,
      body: body,
      status: MessageStatus.queued,
      mine: true,
      seq: seq,
      protocolVersion: Wire.version,
      recipients: List<String>.unmodifiable(recipients),
      originSig: originSig,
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

  static int _statusRank(MessageStatus status) => switch (status) {
    MessageStatus.queued => 0,
    MessageStatus.sent => 1,
    MessageStatus.delivered => 2,
    MessageStatus.seen => 3,
    MessageStatus.seenAll => 4,
  };

  /// Derives the visible receipt state from the intended recipient snapshot.
  ///
  /// The sender is never counted. One blue tick means at least one but not
  /// all current recipients read the message; two blue ticks mean every
  /// current recipient read it. Recipients that were removed from the
  /// ecosystem after the message was sent no longer block delivery or read
  /// state, while the original snapshot stays stored for history.
  static MessageStatus _deriveStatus(
    ChatMessage message, {
    Set<String>? activeMemberIds,
  }) {
    final Set<String> recipients = {
      for (final String id in message.recipients)
        if (id != message.senderId &&
            (activeMemberIds == null || activeMemberIds.contains(id)))
          id,
    };
    if (recipients.isEmpty) {
      return message.status == MessageStatus.queued
          ? MessageStatus.sent
          : message.status;
    }
    final Set<String> read = message.readBy.intersection(recipients);
    final Set<String> delivered = message.deliveredTo.intersection(recipients);
    final MessageStatus base = delivered.length >= recipients.length
        ? MessageStatus.delivered
        : (message.status == MessageStatus.queued
              ? MessageStatus.queued
              : MessageStatus.sent);
    if (read.isNotEmpty) {
      if (read.length >= recipients.length) return MessageStatus.seenAll;
      return MessageStatus.seen;
    }
    return base;
  }

  Set<String>? _activeMemberIds(String ecosystemId) {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return null;
    return {for (final EcosystemMember m in ecosystem.members) m.deviceId};
  }

  /// Re-derives the status of this device's messages after a membership change
  /// or when a page loads, preserving the original recipient snapshot.
  Future<void> _reconcileReceiptStates(String ecosystemId) async {
    final List<ChatMessage>? messages = _messages[ecosystemId];
    if (messages == null || messages.isEmpty) return;
    final Set<String>? active = _activeMemberIds(ecosystemId);
    bool changed = false;
    final List<ChatMessage> next = List<ChatMessage>.of(messages);
    for (int i = 0; i < next.length; i++) {
      final ChatMessage message = next[i];
      if (!message.mine || message.recipients.isEmpty) continue;
      final MessageStatus derived = _deriveStatus(
        message,
        activeMemberIds: active,
      );
      if (derived == message.status) continue;
      final ChatMessage updated = message.copyWith(status: derived);
      next[i] = updated;
      changed = true;
      await _repository?.updateMessageState(
        ecosystemId,
        message.id,
        status: derived,
        deliveredTo: updated.deliveredTo.toList(),
        readBy: updated.readBy.toList(),
      );
    }
    if (changed) _messages[ecosystemId] = next;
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
    final ChatMessage current = messages[index];
    if (current.status == status) return;
    // A late "sent" update must never downgrade a receipt that already
    // arrived from a peer.
    if (_statusRank(status) < _statusRank(current.status)) return;
    await _repository?.updateMessageStatus(ecosystemId, messageId, status);
    _messages[ecosystemId] = [
      ...messages.sublist(0, index),
      current.copyWith(status: status),
      ...messages.sublist(index + 1),
    ];
    _notify();
  }

  /// Loads one message from the open page or, when that page is not loaded,
  /// straight from the repository. Receipts must work even when the table is
  /// closed.
  Future<ChatMessage?> _messageForReceipt(
    String ecosystemId,
    String messageId,
  ) async {
    final List<ChatMessage>? cached = _messages[ecosystemId];
    if (cached != null) {
      final int index = cached.indexWhere((ChatMessage m) => m.id == messageId);
      if (index >= 0) return cached[index];
    }
    return _repository?.loadMessage(
      ecosystemId,
      messageId,
      mineDeviceId: deviceId,
    );
  }

  /// Adds a delivery or read acknowledgement for one message and persists the
  /// new receipt state. Works with or without the table open, rejects messages
  /// this device did not send, and is idempotent.
  Future<ChatMessage?> _applyReceipt(
    String ecosystemId,
    String messageId, {
    String? deliveredBy,
    String? readBy,
  }) async {
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return null;
    final List<ChatMessage>? messages = _messages[ecosystemId];
    int index = -1;
    ChatMessage? current;
    if (messages != null) {
      index = messages.indexWhere((ChatMessage m) => m.id == messageId);
      if (index >= 0) current = messages[index];
    }
    current ??= await _repository?.loadMessage(
      ecosystemId,
      messageId,
      mineDeviceId: deviceId,
    );
    if (current == null) return null;
    // Only the sender of a message may own its delivery/read state.
    if (current.senderId != deviceId) return null;
    final Set<String> delivered = {...current.deliveredTo};
    final Set<String> read = {...current.readBy};
    bool changed = false;
    if (deliveredBy != null && delivered.add(deliveredBy)) changed = true;
    if (readBy != null) {
      if (read.add(readBy)) changed = true;
      if (delivered.add(readBy)) changed = true;
    }
    if (!changed) return current;
    final ChatMessage next = current.copyWith(
      deliveredTo: Set<String>.unmodifiable(delivered),
      readBy: Set<String>.unmodifiable(read),
    );
    final MessageStatus derived = _deriveStatus(
      next,
      activeMemberIds: {
        for (final EcosystemMember m in ecosystem.members) m.deviceId,
      },
    );
    final ChatMessage updated = next.copyWith(status: derived);
    await _repository?.updateMessageState(
      ecosystemId,
      messageId,
      status: derived,
      deliveredTo: updated.deliveredTo.toList(),
      readBy: updated.readBy.toList(),
    );
    if (messages != null && index >= 0) {
      _messages[ecosystemId] = [
        ...messages.sublist(0, index),
        updated,
        ...messages.sublist(index + 1),
      ];
      _notify();
    }
    return updated;
  }

  /// Sends read receipts for every unread incoming message in the ecosystem,
  /// including older messages outside the loaded page. Only runs while the
  /// table is really visible and the app is focused.
  Future<void> _markVisibleMessagesRead(String ecosystemId) async {
    if (!_appForeground) return;
    if (!_visibleTables.contains(ecosystemId)) return;
    final AppRepository? repository = _repository;
    if (repository == null) return;
    final List<ChatMessage> unread = await repository.loadUnreadIncoming(
      ecosystemId,
      deviceId,
    );
    if (unread.isEmpty) {
      if ((_unread[ecosystemId] ?? 0) != 0) {
        _unread[ecosystemId] = 0;
        _notify();
      }
      return;
    }
    final Map<String, List<String>> bySender = {};
    final Map<String, ChatMessage> updatedById = {};
    for (final ChatMessage message in unread) {
      if (message.senderId == deviceId) continue;
      final ChatMessage next = message.copyWith(
        readBy: Set<String>.unmodifiable({...message.readBy, deviceId}),
      );
      await repository.updateMessageState(
        ecosystemId,
        message.id,
        status: next.status,
        deliveredTo: next.deliveredTo.toList(),
        readBy: next.readBy.toList(),
      );
      updatedById[message.id] = next;
      bySender.putIfAbsent(message.senderId, () => []).add(message.id);
    }
    final List<ChatMessage>? cached = _messages[ecosystemId];
    if (cached != null && updatedById.isNotEmpty) {
      _messages[ecosystemId] = [
        for (final ChatMessage message in cached)
          updatedById[message.id] ?? message,
      ];
    }
    _unread[ecosystemId] = 0;
    for (final MapEntry<String, List<String>> entry in bySender.entries) {
      for (int i = 0; i < entry.value.length; i += 200) {
        final int end = i + 200 > entry.value.length
            ? entry.value.length
            : i + 200;
        await _sendReceiptTo(
          entry.key,
          'read',
          ecosystemId,
          entry.value.sublist(i, end),
        );
      }
    }
    _notify();
  }

  /// Sends one signed delivery or read receipt to [targetId], or relays it
  /// through other connected ecosystem members when they are not directly
  /// connected. The original author's signature travels with the frame so a
  /// relay cannot forge a receipt.
  Future<void> _sendReceiptTo(
    String targetId,
    String type,
    String ecosystemId,
    List<String> messageIds,
  ) async {
    if (messageIds.isEmpty) return;
    final LocalIdentity? identity = _identity;
    final LanMesh? mesh = _mesh;
    if (identity == null || mesh == null) return;
    final String signature = await identity.crypto.sign(
      Wire.canonicalReceipt(
        type: type,
        authorId: deviceId,
        ecosystemId: ecosystemId,
        messageIds: messageIds,
      ),
    );
    final Map<String, Object?> body = {
      'ecosystemId': ecosystemId,
      'messageIds': messageIds,
      'authorId': deviceId,
      'authorKey': identity.publicKeyBase64,
      'originSig': signature,
      'receiptId': 'rcpt_${Wire.randomNonce(8)}',
    };
    if (await mesh.send(targetId, type, body)) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return;
    final List<String> relay = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId &&
            member.deviceId != targetId &&
            isConnected(member.deviceId))
          member.deviceId,
    ];
    if (relay.isNotEmpty) await mesh.broadcast(relay, type, body);
  }

  /// Re-sends delivery and read receipts after a peer reconnects, so a sender
  /// that was offline sees the status that was recorded locally.
  Future<void> _sendReceiptsTo(String peerId) async {
    final AppRepository? repository = _repository;
    final LanMesh? mesh = _mesh;
    if (repository == null || mesh == null) return;
    for (final Ecosystem ecosystem in _ecosystems.values) {
      if (!ecosystem.contains(deviceId) || !ecosystem.contains(peerId)) {
        continue;
      }
      final List<MessageMeta> index = await repository.loadMessageIndex(
        ecosystem.id,
      );
      // Send receipts for all incoming messages, not only those authored by
      // this peer: the peer may relay them to the real sender when sender and
      // recipient are not directly connected.
      final List<String> incoming = [
        for (final MessageMeta meta in index)
          if (meta.senderId != deviceId) meta.id,
      ];
      for (int i = 0; i < incoming.length; i += 200) {
        final List<String> batch = incoming.sublist(
          i,
          i + 200 > incoming.length ? incoming.length : i + 200,
        );
        await _sendReceiptTo(peerId, 'ack', ecosystem.id, batch);
      }
      final List<LocalReadReceipt> receipts = await repository
          .loadLocalReadReceipts(ecosystem.id, deviceId);
      final List<String> read = [
        for (final LocalReadReceipt receipt in receipts) receipt.messageId,
      ];
      for (int i = 0; i < read.length; i += 200) {
        final List<String> batch = read.sublist(
          i,
          i + 200 > read.length ? read.length : i + 200,
        );
        await _sendReceiptTo(peerId, 'read', ecosystem.id, batch);
      }
    }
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

  Future<void> setNotificationsEnabled(bool value) async {
    if (_notificationsEnabled == value) return;
    _notificationsEnabled = value;
    _configureEngine();
    _persist();
    _notify();
    if (value && !kIsWeb) {
      await _requestNotificationPermission();
      if (!_disposed) {
        if (_notificationPermission == NotificationPermission.denied) {
          _notice =
              'The operating system blocked notifications. In-app banners '
              'still work.';
        } else if (_notificationPermission ==
            NotificationPermission.unavailable) {
          _notice =
              'System notifications are not available on this device. '
              'In-app banners still work.';
        }
        _configureEngine();
        _notify();
      }
    }
  }

  Future<void> setNotificationCategory(
    NotificationCategory category,
    bool value,
  ) async {
    if ((_notificationCategories[category] ?? true) == value) return;
    _notificationCategories[category] = value;
    _configureEngine();
    _persist();
    _notify();
  }

  Future<void> _requestNotificationPermission() async {
    if (kIsWeb) return;
    final bool granted = await NotificationService.requestPermission();
    NotificationPermission status =
        await NotificationService.permissionStatus();
    if (granted &&
        (status == NotificationPermission.unknown ||
            status == NotificationPermission.unavailable)) {
      status = NotificationPermission.granted;
    }
    if (!granted && status == NotificationPermission.unknown) {
      status = NotificationPermission.denied;
    }
    _notificationPermission = status;
  }

  // ------------------------------------------------------------ notifications

  NotificationEngine get _engineRef {
    final NotificationEngine engine = _engine ??=
        notificationEngine ??
        NotificationEngine(onEvent: _showBannerNotification);
    engine.onEvent = _showBannerNotification;
    return engine;
  }

  void _configureEngine() {
    final NotificationEngine engine = _engineRef;
    engine.enabled = _notificationsEnabled;
    engine.foreground = _appForeground;
    engine.permission = _notificationPermission;
    for (final NotificationCategory category in NotificationCategory.values) {
      engine.categories[category] = _notificationCategories[category] ?? true;
    }
  }

  void _listenForNotificationRoutes() {
    if (!_notificationListener) {
      NotificationService.listen(_onNotificationRoute);
      _notificationListener = true;
    }
    unawaited(
      NotificationService.consumeInitialRoute().then((route) {
        if (route != null && !_disposed) _onNotificationRoute(route);
      }),
    );
  }

  void _onNotificationRoute(Map<String, Object?> route) {
    if (_disposed) return;
    _pendingRoute = route;
    _bannerNotification = null;
    _bannerTimer?.cancel();
    _notify();
  }

  /// Opens the route of the toast the user tapped inside the app.
  void openBannerNotification() {
    final AppNotification? notification = _bannerNotification;
    if (notification == null) return;
    _bannerNotification = null;
    _bannerTimer?.cancel();
    _pendingRoute = notification.toRoute();
    _notify();
  }

  void dismissBannerNotification() {
    if (_bannerNotification == null) return;
    _bannerTimer?.cancel();
    _bannerNotification = null;
    _notify();
  }

  /// Raises one notification through the central engine. The engine handles
  /// deduplication, category filters, permission checks, the in-app toast and
  /// the native delivery queue. Duplicate events with the same key are
  /// collapsed, and the user's own actions never raise a notification.
  void _notifyEvent(AppNotification notification) {
    if (_disposed) return;
    _configureEngine();
    _engineRef.emit(notification);
  }

  /// Shows the in-app Amethyst toast that mirrors native notifications.
  void _showBannerNotification(AppNotification notification) {
    if (_disposed) return;
    _bannerTimer?.cancel();
    _bannerNotification = notification;
    _bannerTimer = Timer(const Duration(seconds: 5), () {
      if (identical(_bannerNotification, notification)) {
        _bannerNotification = null;
        _notify();
      }
    });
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
    _completeDownloadWaiter(key, null);
    _notify();
    _notifyEvent(
      AppNotification(
        key: 'download:$key:failed',
        title: 'File transfer failed',
        body: message,
        target: NotificationTarget.table,
        category: NotificationCategory.files,
        ecosystemId: ecosystemId,
      ),
    );
  }

  void _completeDownloadWaiter(String key, String? path) {
    final Completer<String?>? waiter = _downloadWaiters.remove(key);
    if (waiter != null && !waiter.isCompleted) waiter.complete(path);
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
    final List<String> recipients = [
      for (final EcosystemMember member in ecosystem.members)
        if (member.deviceId != deviceId) member.deviceId,
    ];
    final FileAttachment attachment = stored.toAttachment(deviceId);
    final String messageId = 'msg_${Wire.randomNonce(10)}';
    final DateTime now = DateTime.now();
    final int seq = _nextSequence(ecosystemId, deviceId);
    final String originSig = await _signMessage(
      messageId: messageId,
      ecosystemId: ecosystemId,
      senderId: deviceId,
      seq: seq,
      sentAt: now.millisecondsSinceEpoch,
      kind: MessageKind.file.name,
      body: stored.name,
      attachment: attachment.toJson(),
    );
    final ChatMessage message = ChatMessage(
      id: messageId,
      ecosystemId: ecosystemId,
      senderId: deviceId,
      senderName: deviceName,
      createdAt: now,
      body: stored.name,
      kind: MessageKind.file,
      attachment: attachment,
      status: MessageStatus.queued,
      mine: true,
      seq: seq,
      protocolVersion: Wire.version,
      recipients: List<String>.unmodifiable(recipients),
      originSig: originSig,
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
      final String sha256 = await files.cachedOrComputeHash(
        ecosystemId: ecosystemId,
        fileId: fileId,
        file: file,
      );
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
      final int windowBytes = FileLimits.chunkBytes * FileLimits.windowChunks;
      while (offset < serve.size) {
        if (serve.cancelled || !isConnected(serve.peerId)) return;
        final int remainingWindow = serve.size - offset;
        final int windowTarget =
            offset +
            (remainingWindow < windowBytes ? remainingWindow : windowBytes);
        // Register the cumulative acknowledgement before sending the window,
        // so a fast acknowledgement cannot be missed.
        final Future<int> ackFuture = serve.waitForAck(
          windowTarget,
          const Duration(seconds: 30),
        );
        int cursor = offset;
        int chunks = 0;
        while (cursor < windowTarget && chunks < FileLimits.windowChunks) {
          if (serve.cancelled || !isConnected(serve.peerId)) return;
          await reader.setPosition(cursor);
          final int remaining = serve.size - cursor;
          final List<int> chunk = await reader.read(
            remaining < FileLimits.chunkBytes
                ? remaining
                : FileLimits.chunkBytes,
          );
          if (chunk.isEmpty) {
            throw const FileTransferException(
              'The shared file could not be read from this device.',
            );
          }
          final bool sent =
              await _mesh?.send(serve.peerId, 'fileChunk', {
                'ecosystemId': serve.ecosystemId,
                'fileId': serve.fileId,
                'offset': cursor,
                'data': base64Encode(chunk),
              }) ??
              false;
          if (!sent) {
            throw const FileTransferException('The connection closed.');
          }
          cursor += chunk.length;
          chunks++;
        }
        final int acked = await ackFuture;
        if (serve.cancelled) return;
        if (acked < windowTarget) {
          throw const FileTransferException(
            'The other device did not confirm the file data.',
          );
        }
        offset = windowTarget;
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
    if (serve != null && offset >= serve.expectedAck) {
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
    final String name = _findAttachment(ecosystemId, fileId)?.name ?? 'File';
    _notifyEvent(
      AppNotification(
        key: 'file:$fileId:started',
        title: 'File transfer started',
        body: 'Downloading $name',
        target: NotificationTarget.table,
        category: NotificationCategory.files,
        ecosystemId: ecosystemId,
        unique: false,
        cooldown: const Duration(seconds: 20),
      ),
    );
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
    receive.chunksSinceAck++;
    if (receive.chunksSinceAck >= FileLimits.ackEvery ||
        receive.session.written >= receive.session.expectedSize) {
      receive.chunksSinceAck = 0;
      await _mesh?.send(fromDeviceId, 'fileAck', {
        'ecosystemId': ecosystemId,
        'fileId': fileId,
        'offset': receive.session.written,
      });
    }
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
        mimeType: stored.mimeType ?? receive.attachment.mimeType,
      );
      _downloads[key] = DownloadState(
        ecosystemId: ecosystemId,
        fileId: fileId,
        phase: DownloadPhase.completed,
        receivedBytes: stored.size,
        totalBytes: stored.size,
        savedPath: saved.path,
      );
      _downloadPaths[key] = saved.path;
      _persist();
      _completeDownloadWaiter(key, saved.path);
      _notice = '${stored.name} was saved to ${saved.path}';
      _notify();
      _notifyEvent(
        AppNotification(
          key: 'file:$fileId:downloaded',
          title: 'File received',
          body: '${stored.name} was saved to Downloads',
          target: NotificationTarget.table,
          category: NotificationCategory.files,
          ecosystemId: ecosystemId,
        ),
      );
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
      _completeDownloadWaiter(key, null);
      _notify();
      _notifyEvent(
        AppNotification(
          key: 'file:$fileId:failed',
          title: 'File transfer failed',
          body: '${receive.attachment.name} could not be saved',
          target: NotificationTarget.table,
          category: NotificationCategory.files,
          ecosystemId: ecosystemId,
        ),
      );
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
    _completeDownloadWaiter(receive.key, null);
    _notify();
    _notifyEvent(
      AppNotification(
        key: 'download:${receive.key}:failed',
        title: 'File transfer failed',
        body: message,
        target: NotificationTarget.table,
        category: NotificationCategory.files,
        ecosystemId: receive.ecosystemId,
      ),
    );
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
    _completeDownloadWaiter(key, null);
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
    _completeDownloadWaiter(receive.key, null);
    _notify();
  }

  // ------------------------------------------------------------ open files

  /// Returns a local copy of an attachment: the previously downloaded file in
  /// the system Downloads folder, the saved copy from this session, or the
  /// verified shared copy on this device.
  String? _existingLocalPath(String ecosystemId, String fileId) {
    final String key = _fileKey(ecosystemId, fileId);
    final String? savedPath = _downloadPaths[key] ?? _downloads[key]?.savedPath;
    if (savedPath != null && savedPath.isNotEmpty) {
      if (savedPath.startsWith('content://')) return savedPath;
      if (File(savedPath).existsSync()) return savedPath;
    }
    final File? shared = _files?.localSharedFile(ecosystemId, fileId);
    if (shared != null && shared.existsSync()) return shared.path;
    return null;
  }

  Future<String?> _waitForDownload(
    String key,
    String ecosystemId,
    String fileId,
  ) async {
    final String? existing = _existingLocalPath(ecosystemId, fileId);
    if (existing != null) return existing;
    final DownloadState? state = _downloads[key];
    if (state?.phase == DownloadPhase.completed) {
      return state?.savedPath ?? existing;
    }
    if (state?.phase == DownloadPhase.failed) return null;
    final Completer<String?> waiter = _downloadWaiters.putIfAbsent(
      key,
      () => Completer<String?>(),
    );
    final String? result = await waiter.future.timeout(
      const Duration(minutes: 15),
      onTimeout: () => null,
    );
    return result ?? _existingLocalPath(ecosystemId, fileId);
  }

  /// Opens a shared file from Amethyst Table with the operating system's
  /// default application. If the file is not on this device yet it is
  /// downloaded to the system Downloads directory first, then opened.
  ///
  /// Returns null on success, or a user-visible error message.
  Future<String?> openSharedFile(String ecosystemId, String fileId) async {
    if (!FileLimits.isFileId(fileId)) return 'Invalid file reference.';
    final FileAttachment? attachment = _findAttachment(ecosystemId, fileId);
    if (attachment == null) {
      return 'This attachment does not belong to the selected ecosystem.';
    }
    final String key = _fileKey(ecosystemId, fileId);
    String? path = _existingLocalPath(ecosystemId, fileId);
    if (path == null) {
      final bool alreadyDownloading =
          _receives.containsKey(key) ||
          _downloads[key]?.phase == DownloadPhase.downloading;
      if (!alreadyDownloading) {
        final bool started = await downloadFile(ecosystemId, fileId);
        if (!started) {
          path ??= _existingLocalPath(ecosystemId, fileId);
          if (path == null) {
            final String message =
                _downloads[key]?.error ?? 'Could not download the file.';
            _notice = message;
            _notify();
            return message;
          }
        }
      }
      path ??= await _waitForDownload(key, ecosystemId, fileId);
    }
    if (path == null) {
      final String message =
          _downloads[key]?.error ?? 'The download did not finish.';
      _notice = message;
      _notify();
      return message;
    }
    final String? error = await FileOpenService.open(
      path,
      mimeType: attachment.mimeType,
    );
    if (error != null) {
      _notice = error;
      _notify();
      return error;
    }
    return null;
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
    await _sendReceiptsTo(peerId);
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
    if (_removedDevices.contains(fromDeviceId)) return;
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
        case 'read':
          await _onRead(fromDeviceId, frame);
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
          // Verification and export can be slow; finish them outside the
          // shared frame chain so chat and receipts keep flowing.
          unawaited(_onFileEnd(fromDeviceId, frame));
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
    _notifyEvent(
      AppNotification(
        key: 'invite:${invitation.id}',
        title: 'New ecosystem invitation',
        body: '${invitation.fromDeviceName} invited you to $name',
        target: NotificationTarget.invitations,
        category: NotificationCategory.invitations,
      ),
    );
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
      _notifyEvent(
        AppNotification(
          key: 'joined:$ecosystemId:$fromDeviceId',
          title: 'Invitation accepted',
          body: '${accepting.name} joined ${updated.name}',
          target: NotificationTarget.ecosystem,
          category: NotificationCategory.invitations,
          ecosystemId: ecosystemId,
        ),
      );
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
    final Invitation rejected = _invitations.removeAt(index);
    _persist();
    _notify();
    final String who = _peers[fromDeviceId]?.name ?? 'The invited device';
    _notifyEvent(
      AppNotification(
        key: 'invite:$invitationId:declined',
        title: 'Invitation declined',
        body: '$who declined the invitation to ${rejected.ecosystemName}',
        target: NotificationTarget.ecosystem,
        category: NotificationCategory.invitations,
        ecosystemId: rejected.ecosystemId,
      ),
    );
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
    final Invitation cancelled = _invitations.removeAt(index);
    _persist();
    _notify();
    final String who = _peers[fromDeviceId]?.name ?? cancelled.fromDeviceName;
    _notifyEvent(
      AppNotification(
        key: 'invite:$invitationId:cancelled',
        title: 'Invitation cancelled',
        body: '$who cancelled the invitation to ${cancelled.ecosystemName}',
        target: NotificationTarget.invitations,
        category: NotificationCategory.invitations,
      ),
    );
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

    final bool sameMemberIds = _sameMemberIds(incoming.members, local.members);
    final bool selfRemoved = !incoming.contains(deviceId);

    // Only the creator (administrator) may change who is in the ecosystem,
    // including removing this device from the local member list, and only the
    // creator may advance the membership revision.
    if (fromDeviceId != local.createdBy) {
      if (!sameMemberIds || selfRemoved) return;
      if (incoming.revision < local.revision) return;
      // A regular member may only publish its own display-name change.
      // Everything else must match, and the revision is never advanced so a
      // member cannot block later creator membership updates.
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
      final Ecosystem merged = local.copyWith(
        revision: local.revision,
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

    if (incoming.revision < local.revision) return;
    if (selfRemoved) {
      await _removeEcosystemLocal(incoming.id);
      return;
    }

    // The creator is authoritative for membership changes and revisions.
    final Ecosystem accepted = incoming;

    _ecosystems[incoming.id] = accepted;
    unawaited(_reconcileReceiptStates(incoming.id));
    _invitations.removeWhere(
      (Invitation invitation) =>
          invitation.isIncoming &&
          invitation.ecosystemId == incoming.id &&
          invitation.fromDeviceId == fromDeviceId &&
          invitation.status == InvitationStatus.accepted,
    );
    _persist();
    _notify();

    // Membership activity notifications for members other than this device.
    final Set<String> before = {
      for (final EcosystemMember member in local.members) member.deviceId,
    };
    final Set<String> after = {
      for (final EcosystemMember member in accepted.members) member.deviceId,
    };
    for (final EcosystemMember member in accepted.members) {
      if (member.deviceId == deviceId || before.contains(member.deviceId)) {
        continue;
      }
      _notifyEvent(
        AppNotification(
          key: 'joined:${accepted.id}:${member.deviceId}',
          title: 'Member joined',
          body: '${member.name} joined ${accepted.name}',
          target: NotificationTarget.ecosystem,
          category: NotificationCategory.ecosystem,
          ecosystemId: accepted.id,
        ),
      );
    }
    for (final EcosystemMember member in local.members) {
      if (member.deviceId == deviceId || after.contains(member.deviceId)) {
        continue;
      }
      _notifyEvent(
        AppNotification(
          key: 'left:${accepted.id}:${member.deviceId}',
          title: 'Member left',
          body: '${member.name} left ${accepted.name}',
          target: NotificationTarget.ecosystem,
          category: NotificationCategory.ecosystem,
          ecosystemId: accepted.id,
        ),
      );
    }
  }

  Future<void> _onRemoved(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    if (ecosystemId == null) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return;
    if (ecosystem.createdBy != fromDeviceId) return;
    await _removeEcosystemLocal(ecosystemId);
    _notifyEvent(
      AppNotification(
        key: 'removed:$ecosystemId:${ecosystem.revision}',
        title: 'Removed from ecosystem',
        body: 'You were removed from ${ecosystem.name}',
        target: NotificationTarget.ecosystems,
        category: NotificationCategory.ecosystem,
      ),
    );
  }

  Future<void> _onLeave(String fromDeviceId, IncomingFrame frame) async {
    final String? ecosystemId = frame.string('ecosystemId');
    if (ecosystemId == null) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null || !ecosystem.contains(fromDeviceId)) return;
    if (fromDeviceId == deviceId) return;

    final EcosystemMember? leaver = ecosystem.member(fromDeviceId);
    // A regular member leaving must not advance the creator-owned revision.
    final Ecosystem updated = ecosystem.withMembership(
      List<EcosystemMember>.unmodifiable(
        ecosystem.members.where(
          (EcosystemMember member) => member.deviceId != fromDeviceId,
        ),
      ),
      revision: ecosystem.createdBy == fromDeviceId
          ? ecosystem.revision + 1
          : ecosystem.revision,
    );
    _ecosystems[ecosystemId] = updated;
    _persist();
    _notify();
    _notifyEvent(
      AppNotification(
        key: 'left:$ecosystemId:$fromDeviceId',
        title: 'Member left',
        body:
            '${leaver?.name ?? _peers[fromDeviceId]?.name ?? 'A member'} '
            'left ${ecosystem.name}',
        target: NotificationTarget.ecosystem,
        category: NotificationCategory.ecosystem,
        ecosystemId: ecosystemId,
      ),
    );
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
    _notifyEvent(
      AppNotification(
        key: 'deleted:$ecosystemId',
        title: 'Ecosystem deleted',
        body: '${ecosystem.name} was deleted by its creator',
        target: NotificationTarget.ecosystems,
        category: NotificationCategory.ecosystem,
      ),
    );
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
    final bool relayed = senderId != fromDeviceId;
    if (relayed) {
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

    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    final int rawSentAt = frame.integer('sentAt') ?? nowMs;
    final String originSig = frame.string('originSig') ?? '';
    // A relay may not forge another member's message. The original author
    // must have signed every field that is stored or shown.
    if (relayed || originSig.isNotEmpty) {
      if (originSig.isEmpty) return;
      final Uint8List? senderKey = await _authorKey(
        senderId,
        frame.string('senderKey'),
      );
      if (senderKey == null) return;
      final bool valid = await DeviceCrypto.verify(
        message: Wire.canonicalMessage(
          messageId: messageId,
          ecosystemId: ecosystemId,
          senderId: senderId,
          seq: seq,
          sentAt: rawSentAt,
          kind: attachment != null
              ? MessageKind.file.name
              : MessageKind.text.name,
          body: body,
          attachment: attachment?.toJson(),
        ),
        signatureBase64: originSig,
        publicKeyBytes: senderKey,
      );
      if (!valid) return;
    }

    // Clamp untrusted sender timestamps so a skewed or hostile clock cannot
    // place messages far in the future or before the ecosystem existed.
    int safeSentAt = rawSentAt;
    if (safeSentAt > nowMs + Wire.clockSkewSeconds * 1000) safeSentAt = nowMs;
    final int ecoStart = ecosystem.createdAt.millisecondsSinceEpoch;
    if (safeSentAt < ecoStart - Wire.clockSkewSeconds * 1000) {
      safeSentAt = ecoStart;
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
      // Reject absurd sequence jumps. Gaps inside this bound still sync, so
      // a missing message can be fetched later without poisoning the cursor.
      final int maxKnownSeq = senderOwners.keys.isEmpty
          ? 0
          : senderOwners.keys.reduce((int a, int b) => a > b ? a : b);
      if (seq > maxKnownSeq + 1000) return;
      final Object? rawRecipients = frame.body['recipients'];
      final List<String> recipients = rawRecipients is List
          ? [
              for (final Object? item in rawRecipients)
                if (item is String && item.isNotEmpty) item,
            ]
          : const [];

      final ChatMessage message = ChatMessage(
        id: messageId,
        ecosystemId: ecosystemId,
        senderId: senderId,
        senderName:
            frame.string('senderName') ??
            _peers[senderId]?.name ??
            'Nearby device',
        createdAt: DateTime.fromMillisecondsSinceEpoch(safeSentAt),
        body: body,
        kind: attachment != null ? MessageKind.file : MessageKind.text,
        attachment: attachment,
        status: MessageStatus.sent,
        seq: seq,
        protocolVersion: protocolVersion,
        recipients: List<String>.unmodifiable(recipients.take(200)),
        originSig: originSig,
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
      final bool visible =
          _appForeground && _visibleTables.contains(ecosystemId);
      if (!visible) {
        _unread[ecosystemId] = (_unread[ecosystemId] ?? 0) + 1;
      }
      if (_notificationsEnabled) {
        _notice = 'New message in ${ecosystem.name}';
      }
      _notify();
      if (visible) {
        unawaited(_markVisibleMessagesRead(ecosystemId));
      } else {
        final bool isFile = message.kind == MessageKind.file;
        final String preview = message.body.length > 120
            ? '${message.body.substring(0, 117)}…'
            : message.body;
        _notifyEvent(
          AppNotification(
            key: 'msg:$messageId',
            title: isFile
                ? 'File shared in ${ecosystem.name}'
                : 'New message in ${ecosystem.name}',
            body: isFile ? message.body : preview,
            target: NotificationTarget.table,
            category: isFile
                ? NotificationCategory.files
                : NotificationCategory.messages,
            ecosystemId: ecosystemId,
          ),
        );
      }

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

    // Tell the original author it was delivered, through a relay if needed.
    if (relayed) {
      await _sendReceiptTo(senderId, 'ack', ecosystemId, [messageId]);
    } else {
      await _mesh?.send(fromDeviceId, 'ack', {
        'ecosystemId': ecosystemId,
        'messageIds': [messageId],
      });
    }
  }

  static int _compareMessages(ChatMessage a, ChatMessage b) {
    final int byTime = a.createdAt.compareTo(b.createdAt);
    if (byTime != 0) return byTime;
    return a.id.compareTo(b.id);
  }

  Future<void> _onAck(String fromDeviceId, IncomingFrame frame) async {
    await _handleReceipt('ack', fromDeviceId, frame);
  }

  /// A member reports that it really viewed a message in the open table.
  Future<void> _onRead(String fromDeviceId, IncomingFrame frame) async {
    await _handleReceipt('read', fromDeviceId, frame);
  }

  static const int _maxReceiptIds = 2000;

  bool _rememberReceiptId(String id) {
    if (!_seenReceiptIds.add(id)) return false;
    _receiptOrder.add(id);
    while (_receiptOrder.length > _maxReceiptIds) {
      _seenReceiptIds.remove(_receiptOrder.removeAt(0));
    }
    return true;
  }

  /// Applies a delivery/read receipt to the sender's messages even when the
  /// table is not loaded, verifies the original author's signature when the
  /// receipt came through a relay, and forwards it to the original sender.
  Future<void> _handleReceipt(
    String type,
    String fromDeviceId,
    IncomingFrame frame,
  ) async {
    final String? ecosystemId = frame.string('ecosystemId');
    final Object? rawIds = frame.body['messageIds'];
    if (ecosystemId == null || rawIds is! List) return;
    final List<String> ids = [
      for (final Object? id in rawIds)
        if (id is String && id.isNotEmpty) id,
    ];
    if (ids.isEmpty || ids.length > 500) return;
    final Ecosystem? ecosystem = _ecosystems[ecosystemId];
    if (ecosystem == null) return;
    final String authorId = frame.string('authorId') ?? fromDeviceId;
    if (!ecosystem.contains(fromDeviceId) || !ecosystem.contains(authorId)) {
      return;
    }
    if (authorId == deviceId) return;
    final bool relayed = authorId != fromDeviceId;
    final String signature = frame.string('originSig') ?? '';
    if (relayed || signature.isNotEmpty) {
      if (signature.isEmpty) return;
      final Uint8List? key = await _authorKey(
        authorId,
        frame.string('authorKey'),
      );
      if (key == null) return;
      final bool valid = await DeviceCrypto.verify(
        message: Wire.canonicalReceipt(
          type: type,
          authorId: authorId,
          ecosystemId: ecosystemId,
          messageIds: ids,
        ),
        signatureBase64: signature,
        publicKeyBytes: key,
      );
      if (!valid) return;
    }
    final Set<String> targets = {};
    for (final String id in ids) {
      final ChatMessage? message = await _messageForReceipt(ecosystemId, id);
      if (message != null) targets.add(message.senderId);
      await _applyReceipt(
        ecosystemId,
        id,
        deliveredBy: authorId,
        readBy: type == 'read' ? authorId : null,
      );
    }
    // If this device is only a relay for the receipt, forward the original
    // author's signed frame towards the message sender.
    final List<String> forward = [
      for (final String target in targets)
        if (target != deviceId &&
            target != authorId &&
            target != fromDeviceId &&
            ecosystem.contains(target))
          target,
    ];
    if (forward.isEmpty) return;
    final String? receiptId = frame.string('receiptId');
    if (receiptId != null && !_rememberReceiptId(receiptId)) return;
    final Map<String, Object?> body = {
      'ecosystemId': ecosystemId,
      'messageIds': ids,
      'authorId': authorId,
      'authorKey': frame.string('authorKey') ?? _publicKeyBase64For(authorId),
      'originSig': signature,
      'receiptId': ?receiptId,
    };
    final LanMesh? mesh = _mesh;
    if (mesh == null) return;
    for (final String target in forward) {
      if (await mesh.send(target, type, body)) continue;
      final List<String> relay = [
        for (final EcosystemMember member in ecosystem.members)
          if (member.deviceId != deviceId &&
              member.deviceId != target &&
              member.deviceId != authorId &&
              isConnected(member.deviceId))
            member.deviceId,
      ];
      if (relay.isNotEmpty) await mesh.broadcast(relay, type, body);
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
    'recipients': message.recipients,
    if (message.originSig.isNotEmpty) 'originSig': message.originSig,
    if (message.originSig.isNotEmpty)
      'senderKey': _publicKeyBase64For(message.senderId),
  };

  Future<void> _removeEcosystemLocal(
    String ecosystemId, {
    bool deleteHistory = true,
  }) async {
    // Remove the ecosystem row and all of its stored data in one database
    // transaction before touching memory, so a crash cannot leave partial
    // state behind.
    if (deleteHistory) {
      await _repository?.removeEcosystemAtomically(ecosystemId);
    }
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
    // Flush the state change within the shutdown budget; removal is critical.
    try {
      await _saveChain.timeout(_shutdownTimeout);
    } on Object {
      // The database rows are already gone atomically; settings catch up.
    }
    _notify();
  }

  void _pruneExpiredInvitations({bool notify = true}) {
    final int before = _invitations.length;
    final List<Invitation> expiredIncoming = [];
    // Expired pending invites are dropped; accepted ones stay for offline
    // resend until the inviter confirms membership.
    _invitations.removeWhere((Invitation invitation) {
      if (invitation.status == InvitationStatus.accepted) return false;
      if (invitation.status == InvitationStatus.pending &&
          DateTime.now().isAfter(invitation.expiresAt)) {
        if (notify && invitation.isIncoming) expiredIncoming.add(invitation);
        return true;
      }
      return false;
    });
    if (_invitations.length != before) {
      _persist();
      if (notify) _notify();
      for (final Invitation invitation in expiredIncoming) {
        _notifyEvent(
          AppNotification(
            key: 'invite:${invitation.id}:expired',
            title: 'Invitation expired',
            body:
                'The invitation to ${invitation.ecosystemName} from '
                '${invitation.fromDeviceName} expired',
            target: NotificationTarget.invitations,
            category: NotificationCategory.invitations,
          ),
        );
      }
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
      'notificationCategories': {
        for (final NotificationCategory category in NotificationCategory.values)
          category.name: _notificationCategories[category] ?? true,
      },
      'backgroundAutoStart': _backgroundAutoStart,
      'backgroundPreferenceDone': _backgroundPreferenceDone,
      'onboarded': _onboarded,
      'welcomed': _welcomed,
      'lastEcosystemId': _lastEcosystemId,
      'removedDevices': _removedDevices.toList(),
      'downloadPaths': Map<String, String>.of(_downloadPaths),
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
    _bannerTimer?.cancel();
    _bannerTimer = null;
    _bannerNotification = null;
    for (final Completer<String?> waiter in _downloadWaiters.values) {
      if (!waiter.isCompleted) waiter.complete(null);
    }
    _downloadWaiters.clear();
    _meshSubscription?.cancel();
    _resetFileTransfers();
    _engine?.dispose();
    if (notificationEngine == null) _engine = null;
    unawaited(_mesh?.dispose());
    _mesh = null;
    final AppRepository? repository = _repository;
    _repository = null;
    unawaited(_closeRepository(repository));
    super.dispose();
  }

  /// Finishes pending saves but never waits forever, so closing the window on
  /// Windows always completes instead of showing "Not Responding".
  Future<void> _closeRepository(AppRepository? repository) async {
    try {
      await _saveChain.timeout(_shutdownTimeout);
    } on Object {
      // A slow or failed save must not block shutdown.
    }
    try {
      await repository?.close();
    } on Object {
      // Already closed or the process is exiting.
    }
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
  int chunksSinceAck = 0;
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
