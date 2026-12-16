import 'dart:io';

import 'package:amethystecos/app.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory directory;
  late EcosystemController controller;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('amethyst_app_test');
    controller = EcosystemController(
      storageDirectory: directory,
      secretStore: MemorySecretStore(),
      enableMesh: false,
    );
    await controller.initialize();
  });

  tearDown(() async {
    controller.dispose();
    // dispose() closes the SQLite handle after pending saves finish. On
    // Windows the files stay locked until that completes, so retry briefly.
    for (int attempt = 0; attempt < 40; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
        return;
      } on FileSystemException {
        // Still closing; try again.
      }
    }
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AmethystEcosApp(enableSplash: false, controller: controller),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  testWidgets('starts on ecosystems and walks every destination', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(find.text('No ecosystems yet'), findsOneWidget);

    await tester.tap(find.text('Devices'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Rescan'), findsOneWidget);

    await tester.tap(find.text('Invitations'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('No invitations right now'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Scan on open'), findsOneWidget);
  });

  testWidgets('shows a saved ecosystem from disk', (tester) async {
    final Ecosystem? created = await controller.createEcosystem(
      name: 'Violet Nexus',
      deviceIds: const [],
    );
    expect(created, isNotNull);

    await pumpApp(tester);
    expect(find.text('Violet Nexus'), findsOneWidget);
    expect(find.text('Open Amethyst Table'), findsOneWidget);
  });

  testWidgets('an ecosystem card lays out without overflow on a small phone', (
    tester,
  ) async {
    await controller.createEcosystem(
      name: 'Violet Nexus Lab',
      deviceIds: const [],
    );
    await pumpApp(tester, size: const Size(360, 780));

    expect(find.text('Violet Nexus Lab'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create ecosystem button enables after typing a name', (
    tester,
  ) async {
    await pumpApp(tester);

    await tester.tap(find.text('New ecosystem'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final Finder field = find.byType(TextField);
    expect(field, findsOneWidget);
    await tester.enterText(field, 'Midnight Grove');
    await tester.pump();

    await tester.tap(find.text('Create ecosystem').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));

    expect(
      controller.ecosystems.any(
        (ecosystem) => ecosystem.name == 'Midnight Grove',
      ),
      isTrue,
    );
  });

  testWidgets('every destination lays out on a small phone', (tester) async {
    await pumpApp(tester, size: const Size(360, 780));

    for (final String label in const [
      'Devices',
      'Invitations',
      'Settings',
      'Ecosystems',
    ]) {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull, reason: '$label overflowed');
    }
  });
}
