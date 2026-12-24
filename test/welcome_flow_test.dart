import 'dart:io';

import 'package:amethystecos/app.dart';
import 'package:amethystecos/core/constants/app_info.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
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

void main() {
  late Directory directory;
  late MemorySecretStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('amethyst_welcome');
    store = MemorySecretStore();
  });

  tearDown(() async {
    await deleteDirectory(directory);
  });

  EcosystemController createController() => EcosystemController(
    storageDirectory: directory,
    secretStore: store,
    enableMesh: false,
  );

  testWidgets('first launch shows welcome once, then onboarding', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final EcosystemController first = createController();
    await tester.runAsync(() => first.initialize());
    await tester.pumpWidget(AmethystApp(controller: first));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.text(AppInfo.welcomeTitle), findsOneWidget);
    expect(find.text(AppInfo.tagline), findsOneWidget);
    for (final String paragraph in AppInfo.welcomeParagraphs) {
      expect(find.text(paragraph), findsOneWidget);
    }

    await tester.pump(const Duration(seconds: 6));
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Welcome to Amethyst Ecos'), findsOneWidget);
    expect(first.needsWelcome, isFalse);
    expect(first.needsOnboarding, isTrue);
    first.dispose();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
  });

  testWidgets('welcome is not shown again after it was completed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final EcosystemController first = createController();
    await tester.runAsync(() async {
      await first.initialize();
      expect(first.needsWelcome, isTrue);
      first.completeWelcome();
      expect(first.needsWelcome, isFalse);
      await first.completeOnboarding('First phone');
      first.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });

    final EcosystemController second = createController();
    await tester.runAsync(() => second.initialize());
    expect(second.error, isNull);
    expect(second.needsWelcome, isFalse);
    expect(second.needsOnboarding, isFalse);
    await tester.pumpWidget(AmethystApp(controller: second));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text(AppInfo.welcomeTitle), findsNothing);
    expect(find.text('No ecosystems yet'), findsOneWidget);
    second.dispose();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
  });

  test('existing users skip the welcome even without the new flag', () async {
    final EcosystemController first = createController();
    await first.initialize();
    await first.completeOnboarding('Old phone');
    first.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final EcosystemController second = createController();
    await second.initialize();
    expect(second.error, isNull);
    expect(second.needsWelcome, isFalse);
    expect(second.needsOnboarding, isFalse);
    second.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });

  testWidgets('reduced motion shows all welcome text at once', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final EcosystemController controller = createController();
    await tester.runAsync(() async {
      await controller.initialize();
      controller.setMotionEnabled(false);
    });
    await tester.pumpWidget(AmethystApp(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.text(AppInfo.welcomeTitle), findsOneWidget);
    final Iterable<Opacity> opacities = tester.widgetList<Opacity>(
      find.ancestor(
        of: find.text(AppInfo.welcomeParagraphs.last),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacities.any((Opacity o) => o.opacity == 1.0), isTrue);
    controller.dispose();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
  });

  testWidgets('welcome can be replayed from Settings', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final EcosystemController controller = createController();
    await tester.runAsync(() async {
      await controller.initialize();
      await controller.completeOnboarding('My phone');
    });
    await tester.pumpWidget(
      AmethystApp(enableSplash: false, controller: controller),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final Finder replay = find.text('Replay welcome');
    await tester.ensureVisible(replay);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(replay);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(AppInfo.welcomeTitle), findsOneWidget);
    expect(find.text(AppInfo.tagline), findsOneWidget);

    await tester.tap(find.text('Close').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Replay welcome'), findsOneWidget);
    expect(find.text(AppInfo.welcomeTitle), findsNothing);
    controller.dispose();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
  });
}
