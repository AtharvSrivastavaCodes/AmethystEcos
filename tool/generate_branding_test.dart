// Branding asset generator.
//
// Renders the AmethystEcos icon with the same painter the app uses, then
// writes every launcher size. Run it after changing the logo:
//
//   flutter test tool/generate_branding_test.dart
//
// It is a test file so it can use the Flutter engine to rasterise the artwork.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:amethystecos/shared/widgets/branding/amethyst_shard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<Uint8List> _renderPng(int size) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(recorder);
  const AppIconPainter().paint(
    canvas,
    Size(size.toDouble(), size.toDouble()),
  );
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(size, size);
  final ByteData? data = await image.toByteData(
    format: ui.ImageByteFormat.png,
  );
  image.dispose();
  return data!.buffer.asUint8List();
}

void _write(String path, List<int> bytes) {
  final File file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
  // ignore: avoid_print
  print('wrote $path (${bytes.length} bytes)');
}

Uint8List _buildIco(List<Uint8List> pngs, List<int> sizes) {
  final int count = pngs.length;
  final int headerSize = 6 + 16 * count;
  final ByteData header = ByteData(headerSize)
    ..setUint16(0, 0, Endian.little)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, count, Endian.little);

  int offset = headerSize;
  for (int i = 0; i < count; i++) {
    final int size = sizes[i];
    final int base = 6 + i * 16;
    header
      ..setUint8(base, size >= 256 ? 0 : size)
      ..setUint8(base + 1, size >= 256 ? 0 : size)
      ..setUint8(base + 2, 0)
      ..setUint8(base + 3, 0)
      ..setUint16(base + 4, 1, Endian.little)
      ..setUint16(base + 6, 32, Endian.little)
      ..setUint32(base + 8, pngs[i].length, Endian.little)
      ..setUint32(base + 12, offset, Endian.little);
    offset += pngs[i].length;
  }

  final BytesBuilder builder = BytesBuilder()
    ..add(header.buffer.asUint8List());
  for (final Uint8List png in pngs) {
    builder.add(png);
  }
  return builder.toBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('render launcher icons', () async {
    const Map<String, int> android = {
      'mdpi': 48,
      'hdpi': 72,
      'xhdpi': 96,
      'xxhdpi': 144,
      'xxxhdpi': 192,
    };

    for (final MapEntry<String, int> entry in android.entries) {
      final Uint8List png = await _renderPng(entry.value);
      _write(
        'android/app/src/main/res/mipmap-${entry.key}/ic_launcher.png',
        png,
      );
    }

    final List<int> icoSizes = [16, 24, 32, 48, 64, 128, 256];
    final List<Uint8List> icoPngs = [
      for (final int size in icoSizes) await _renderPng(size),
    ];
    _write('windows/runner/resources/app_icon.ico', _buildIco(icoPngs, icoSizes));

    final Uint8List large = await _renderPng(1024);
    _write('assets/branding/app_icon.png', await _renderPng(512));
    _write('packaging/linux/amethystecos.png', await _renderPng(512));
    _write('web/favicon.png', await _renderPng(32));
    _write('web/icons/Icon-192.png', await _renderPng(192));
    _write('web/icons/Icon-512.png', await _renderPng(512));
    _write('web/icons/Icon-maskable-192.png', await _renderPng(192));
    _write('web/icons/Icon-maskable-512.png', await _renderPng(512));
    _write('assets/branding/app_icon_1024.png', large);
  });
}
