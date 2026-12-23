import 'dart:io';

import 'package:amethystecos/app.dart';
import 'package:amethystecos/data/identity/secret_store.dart';
import 'package:amethystecos/data/models/ecosystem.dart';
import 'package:amethystecos/state/ecosystem_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
  late EcosystemController controller;
  late String ecosystemId;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('amethyst_chat_input');
    controller = EcosystemController(
      storageDirectory: directory,
      secretStore: MemorySecretStore(),
      enableMesh: false,
    );
    await controller.initialize();
    final Ecosystem? ecosystem = await controller.createEcosystem(
      name: 'Input Table',
      deviceIds: const [],
    );
    ecosystemId = ecosystem!.id;
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    controller.dispose();
    await deleteDirectory(directory);
  });

  Future<void> openTable(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AmethystEcosApp(enableSplash: false, controller: controller),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('Open Amethyst Table'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TextField), findsOneWidget);
  }

  bool inputFocused(WidgetTester tester) {
    final TextField field = tester.widget<TextField>(find.byType(TextField));
    return field.focusNode?.hasFocus ?? false;
  }

  String inputText(WidgetTester tester) {
    final TextField field = tester.widget<TextField>(find.byType(TextField));
    return field.controller?.text ?? '';
  }

  testWidgets('Enter sends repeatedly and keeps focus on Windows', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await openTable(tester);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(inputFocused(tester), isTrue);

    await tester.enterText(find.byType(TextField), 'First message');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(controller.messagesFor(ecosystemId).map((m) => m.body), [
      'First message',
    ]);
    expect(inputText(tester), isEmpty);
    expect(inputFocused(tester), isTrue, reason: 'focus leaves after Enter');

    // No second click: typing and Enter must work again immediately.
    await tester.enterText(find.byType(TextField), 'Second message');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.messagesFor(ecosystemId).map((m) => m.body), [
      'First message',
      'Second message',
    ]);
    expect(inputFocused(tester), isTrue);

    // Empty and whitespace-only input never creates a message.
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.messagesFor(ecosystemId), hasLength(2));
    expect(inputFocused(tester), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Shift + Enter inserts a newline and does not send', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await openTable(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Line one');
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.messagesFor(ecosystemId), isEmpty);
    expect(inputText(tester), contains('\n'));
    expect(inputFocused(tester), isTrue);

    // Sending afterwards trims the surrounding text and clears the field.
    await tester.enterText(find.byType(TextField), 'Line one\nLine two');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      controller.messagesFor(ecosystemId).single.body,
      'Line one\nLine two',
    );
    expect(inputFocused(tester), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android keyboard send action keeps the field focused', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await openTable(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'From soft keyboard');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      controller.messagesFor(ecosystemId).single.body,
      'From soft keyboard',
    );
    expect(inputText(tester), isEmpty);
    expect(inputFocused(tester), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an attachment appears natively in the Amethyst Table', (
    tester,
  ) async {
    final Directory sourceDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('amethyst_chat_source'),
    ) as Directory;
    final File source = File('${sourceDir.path}/design-notes.txt');
    await tester.runAsync(() async {
      await source.writeAsString('amethyst attachment content');
      expect(await controller.shareFile(ecosystemId, source.path), isTrue);
    });

    await openTable(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('design-notes.txt'), findsOneWidget);
    expect(find.textContaining('TXT file'), findsOneWidget);
    expect(find.text('Shared · available on this device'), findsOneWidget);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
    await tester.runAsync(() async {
      if (await sourceDir.exists()) await sourceDir.delete(recursive: true);
    });
  });

  testWidgets('a failed share shows an error instead of a fake attachment', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.runAsync(() async {
      expect(
        await controller.shareFile(
          ecosystemId,
          '${directory.path}/missing.txt',
        ),
        isFalse,
      );
    });
    expect(controller.messagesFor(ecosystemId), isEmpty);
    expect(controller.notice, contains('no longer exists'));
    debugDefaultTargetPlatformOverride = null;
  });
}
