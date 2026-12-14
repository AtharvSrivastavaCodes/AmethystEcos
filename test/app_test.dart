import 'package:amethystecos/app.dart';
import 'package:amethystecos/features/devices/presentation/widgets/device_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('dashboard shows the ecosystem and its devices', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AmethystEcosApp(enableSplash: false));
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.text('Violet Nexus'), findsOneWidget);
    expect(find.text('Scan network'), findsOneWidget);
    expect(find.byType(DeviceCard), findsWidgets);
  });

  testWidgets('bottom navigation swaps to the devices page', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AmethystEcosApp(enableSplash: false));
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(find.text('Devices'));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Rescan'), findsOneWidget);
  });

  testWidgets('every screen lays out on a small phone', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AmethystEcosApp(enableSplash: false));
    await tester.pump(const Duration(milliseconds: 600));

    for (final String label in const [
      'Devices',
      'Ecosystem',
      'Settings',
      'Overview',
    ]) {
      await tester.tap(find.text(label));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull, reason: '$label overflowed');
    }
  });
}
