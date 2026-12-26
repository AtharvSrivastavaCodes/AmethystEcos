import 'dart:io';

import 'package:amethystecos/app.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/data/net/lan_mesh.dart';
import 'package:amethystecos/data/notifications/notification_engine.dart';
import 'package:amethystecos/data/notifications/notification_service.dart';
import 'package:amethystecos/data/store/app_repository.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> deleteDirectory(Directory directory) async {
  for (int attempt = 0; attempt < 40; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      // SQLite may still be closing on Windows; try again.
    }
  }
}

AppNotification event({
  String key = 'msg:1',
  NotificationCategory category = NotificationCategory.messages,
  bool unique = true,
  Duration cooldown = const Duration(seconds: 10),
}) {
  return AppNotification(
    key: key,
    title: 'New message',
    body: 'Hello',
    target: NotificationTarget.table,
    category: category,
    unique: unique,
    cooldown: cooldown,
  );
}

void main() {
  group('NotificationEngine', () {
    test('master switch and categories filter without side effects', () async {
      final List<AppNotification> seen = [];
      final List<AppNotification> sent = [];
      final NotificationEngine engine = NotificationEngine(
        transport: (AppNotification n) async {
          sent.add(n);
          return true;
        },
        onEvent: seen.add,
      );

      engine.enabled = false;
      engine.emit(event());
      expect(seen, isEmpty);

      engine.enabled = true;
      engine.permission = NotificationPermission.granted;
      engine.categories[NotificationCategory.messages] = false;
      engine.emit(event(key: 'msg:blocked'));
      expect(seen, isEmpty);

      engine.emit(
        event(key: 'inv:1', category: NotificationCategory.invitations),
      );
      await Future<void>.delayed(Duration.zero);
      expect(seen.single.key, 'inv:1');
      expect(sent.single.key, 'inv:1');
      engine.dispose();
    });

    test('unique events are never delivered twice', () async {
      final List<AppNotification> seen = [];
      int sends = 0;
      final NotificationEngine engine = NotificationEngine(
        transport: (AppNotification n) async {
          sends++;
          return true;
        },
        onEvent: seen.add,
      );
      engine.enabled = true;
      engine.permission = NotificationPermission.granted;
      engine.emit(event(key: 'msg:same'));
      engine.emit(event(key: 'msg:same'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen.length, 1);
      expect(sends, 1);
      engine.dispose();
    });

    test(
      'presence events collapse inside the cooldown and repeat after it',
      () async {
        DateTime now = DateTime(2026, 1, 1);
        final List<AppNotification> seen = [];
        final NotificationEngine engine = NotificationEngine(
          transport: (AppNotification n) async => true,
          onEvent: seen.add,
          now: () => now,
        );
        engine.enabled = true;
        engine.permission = NotificationPermission.granted;
        final AppNotification presence = event(
          key: 'device:a:online',
          category: NotificationCategory.devices,
          unique: false,
          cooldown: const Duration(seconds: 30),
        );
        engine.emit(presence);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        engine.emit(presence);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(seen.length, 1);
        now = now.add(const Duration(seconds: 31));
        engine.emit(presence);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(seen.length, 2);
        engine.dispose();
      },
    );

    test(
      'denied permission keeps the in-app event but skips native delivery',
      () async {
        final List<AppNotification> seen = [];
        int sends = 0;
        final NotificationEngine engine = NotificationEngine(
          transport: (AppNotification n) async {
            sends++;
            return true;
          },
          onEvent: seen.add,
        );
        engine.enabled = true;
        engine.permission = NotificationPermission.denied;
        engine.emit(event());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(seen.length, 1);
        expect(sends, 0);
        engine.dispose();
      },
    );

    test('native failure retries a bounded number of times', () async {
      int sends = 0;
      final NotificationEngine engine = NotificationEngine(
        transport: (AppNotification n) async {
          sends++;
          return sends > 1;
        },
        retryDelay: const Duration(milliseconds: 5),
        maxAttempts: 3,
      );
      engine.enabled = true;
      engine.permission = NotificationPermission.granted;
      engine.emit(event());
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(sends, 2);
      engine.dispose();
    });
  });

  group('background preference', () {
    late Directory directory;
    late MemorySecretStore store;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('amethyst_bg_test');
      store = MemorySecretStore();
    });

    tearDown(() async {
      await deleteDirectory(directory);
    });

    test('choice persists after a restart and is asked only once', () async {
      final EcosystemController first = EcosystemController(
        storageDirectory: directory,
        secretStore: store,
        enableMesh: false,
      );
      await first.initialize();
      first.completeWelcome();
      await first.completeOnboarding('First phone', backgroundMode: true);
      expect(first.backgroundAutoStart, isTrue);
      expect(first.needsBackgroundChoice, isFalse);
      first.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final EcosystemController second = EcosystemController(
        storageDirectory: directory,
        secretStore: store,
        enableMesh: false,
      );
      await second.initialize();
      expect(second.needsWelcome, isFalse);
      expect(second.needsOnboarding, isFalse);
      expect(second.needsBackgroundChoice, isFalse);
      expect(second.backgroundAutoStart, isTrue);
      second.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });

    test('existing users without a saved preference are asked once', () async {
      final AppRepository repository = await openAppRepository(
        directory: directory,
      );
      await repository.saveState(
        ecosystems: const [],
        invitations: const [],
        settings: const {'onboarded': true, 'welcomed': true},
      );
      await repository.close();

      final EcosystemController controller = EcosystemController(
        storageDirectory: directory,
        secretStore: store,
        enableMesh: false,
      );
      await controller.initialize();
      expect(controller.needsBackgroundChoice, isTrue);
      await controller.completeBackgroundPreference(false);
      expect(controller.needsBackgroundChoice, isFalse);
      expect(controller.backgroundPreferenceDone, isTrue);
      expect(controller.backgroundAutoStart, isFalse);
      controller.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });

    test('notification settings and categories persist', () async {
      final EcosystemController first = EcosystemController(
        storageDirectory: directory,
        secretStore: store,
        enableMesh: false,
      );
      await first.initialize();
      await first.setNotificationsEnabled(true);
      await first.setNotificationCategory(NotificationCategory.messages, false);
      await first.setNotificationCategory(NotificationCategory.files, false);
      expect(first.notificationsEnabled, isTrue);
      expect(
        first.notificationCategoryEnabled(NotificationCategory.messages),
        isFalse,
      );
      expect(
        first.notificationCategoryEnabled(NotificationCategory.invitations),
        isTrue,
      );
      first.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final EcosystemController second = EcosystemController(
        storageDirectory: directory,
        secretStore: store,
        enableMesh: false,
      );
      await second.initialize();
      expect(second.notificationsEnabled, isTrue);
      expect(
        second.notificationCategoryEnabled(NotificationCategory.messages),
        isFalse,
      );
      expect(
        second.notificationCategoryEnabled(NotificationCategory.files),
        isFalse,
      );
      expect(
        second.notificationCategoryEnabled(NotificationCategory.devices),
        isTrue,
      );
      second.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
  });

  group('notification coverage over the mesh', () {
    late Directory dirA;
    late Directory dirB;
    late EcosystemController a;
    late EcosystemController b;
    late Map<String, LanMesh> meshes;
    late Map<String, MemorySecretStore> stores;
    late List<EcosystemController> controllers;

    Future<EcosystemController> start(Directory directory) async {
      final MemorySecretStore store = stores.putIfAbsent(
        directory.path,
        MemorySecretStore.new,
      );
      final EcosystemController controller = EcosystemController(
        storageDirectory: directory,
        secretStore: store,
        meshBuilder: (identity) {
          final LanMesh mesh = LanMesh(
            identity: identity,
            discoveryEnabled: false,
          );
          meshes[identity.deviceId] = mesh;
          return mesh;
        },
      );
      controllers.add(controller);
      await controller.initialize();
      return controller;
    }

    Future<void> waitFor(
      bool Function() predicate, {
      String? reason,
      Duration timeout = const Duration(seconds: 12),
    }) async {
      final DateTime deadline = DateTime.now().add(timeout);
      while (!predicate()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Timed out waiting for ${reason ?? 'condition'}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }

    setUp(() async {
      dirA = await Directory.systemTemp.createTemp('amethyst_notif_a');
      dirB = await Directory.systemTemp.createTemp('amethyst_notif_b');
      meshes = {};
      stores = {};
      controllers = [];
      a = await start(dirA);
      b = await start(dirB);
      final EcosystemController dialer = a.deviceId.compareTo(b.deviceId) < 0
          ? a
          : b;
      final EcosystemController listener = identical(dialer, a) ? b : a;
      await meshes[dialer.deviceId]!.connectToEndpoint(
        '127.0.0.1',
        meshes[listener.deviceId]!.port!,
      );
      await waitFor(
        () =>
            a.isConnected(b.deviceId) &&
            b.isConnected(a.deviceId) &&
            a.deviceFor(b.deviceId) != null,
        reason: 'authenticated loopback connection',
      );
    });

    tearDown(() async {
      for (final EcosystemController controller in controllers) {
        controller.dispose();
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await deleteDir(dirA);
      await deleteDir(dirB);
    });

    bool noBanner(EcosystemController controller) =>
        controller.bannerNotification == null;

    test('messages notify the receiver, never the sender, and keep working in background', () async {
      await b.setNotificationsEnabled(true);
      b.dismissBannerNotification();
      final Ecosystem? created = await a.createEcosystem(
        name: 'Notification Lab',
        deviceIds: [b.deviceId],
      );
      final String ecosystemId = created!.id;
      await waitFor(() => b.incomingInvitations.isNotEmpty);
      await waitFor(
        () => b.bannerNotification?.title == 'New ecosystem invitation',
        reason: 'invitation notification',
      );

      await a.setNotificationsEnabled(true);
      await b.acceptInvitation(b.incomingInvitations.single.id);
      await waitFor(
        () => a.ecosystemById(ecosystemId)?.contains(b.deviceId) ?? false,
      );
      await waitFor(
        () => a.bannerNotification?.title == 'Invitation accepted',
        reason: 'inviter notification for accepted invitation',
      );

      b.dismissBannerNotification();
      a.dismissBannerNotification();

      // B has the app in the background with the table marked visible.
      await b.openTable(ecosystemId);
      await b.setActive(false);
      b.dismissBannerNotification();
      await a.sendMessage(ecosystemId, 'Hello from A');
      await waitFor(
        () => b.bannerNotification?.title == 'New message in Notification Lab',
        reason: 'receiver message notification',
      );
      expect(b.unreadFor(ecosystemId), 1);
      // The sender's own message must not notify the sender.
      expect(noBanner(a), isTrue);

      // With notifications off the message still arrives, without a banner.
      await b.setNotificationsEnabled(false);
      b.dismissBannerNotification();
      await a.sendMessage(ecosystemId, 'Second message');
      await waitFor(
        () => b.messagesFor(ecosystemId).length >= 2,
        reason: 'message stored while notifications are off',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(noBanner(b), isTrue);
    });
  });

  testWidgets('existing users see the background preference once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final Directory directory = Directory.systemTemp.createTempSync(
      'amethyst_bg_ui',
    );
    final AppRepository repository = await tester.runAsync(
      () => openAppRepository(directory: directory),
    ) as AppRepository;
    await repository.saveState(
      ecosystems: const [],
      invitations: const [],
      settings: const {'onboarded': true, 'welcomed': true},
    );
    await repository.close();

    final EcosystemController controller = EcosystemController(
      storageDirectory: directory,
      secretStore: MemorySecretStore(),
      enableMesh: false,
    );
    await tester.runAsync(() => controller.initialize());
    await tester.pumpWidget(AmethystApp(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.text('Keep Amethyst Ecos Connected'), findsOneWidget);
    expect(find.text('Enable Background Mode'), findsWidgets);
    expect(find.text('Not Now'), findsWidgets);

    await tester.tap(find.text('Not Now').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Keep Amethyst Ecos Connected'), findsNothing);
    expect(find.text('No ecosystems yet'), findsOneWidget);
    expect(controller.backgroundPreferenceDone, isTrue);

    controller.dispose();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.runAsync(() => deleteDir(directory));
  });
}

Future<void> deleteDir(Directory directory) async {
  for (int attempt = 0; attempt < 40; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      // Still closing; try again.
    }
  }
}
