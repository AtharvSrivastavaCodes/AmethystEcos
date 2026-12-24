import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The operating systems Amethyst Ecos currently targets.
enum AppPlatform { windows, linux, android, macos, web, unknown }

extension AppPlatformInfo on AppPlatform {
  /// Stable identifier written to disk and sent over the wire.
  String get storageKey => name;

  static AppPlatform fromStorageKey(String? key) {
    for (final AppPlatform platform in AppPlatform.values) {
      if (platform.name == key) return platform;
    }
    return AppPlatform.unknown;
  }

  String get label => switch (this) {
    AppPlatform.windows => 'Windows',
    AppPlatform.linux => 'Linux',
    AppPlatform.android => 'Android',
    AppPlatform.macos => 'macOS',
    AppPlatform.web => 'Web',
    AppPlatform.unknown => 'Unknown',
  };

  IconData get icon => switch (this) {
    AppPlatform.windows => Icons.desktop_windows_rounded,
    AppPlatform.linux => Icons.terminal_rounded,
    AppPlatform.android => Icons.android_rounded,
    AppPlatform.macos => Icons.laptop_mac_rounded,
    AppPlatform.web => Icons.public_rounded,
    AppPlatform.unknown => Icons.device_unknown_rounded,
  };
}

/// The platform this build runs on.
AppPlatform currentPlatform() {
  if (kIsWeb) return AppPlatform.web;
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => AppPlatform.windows,
    TargetPlatform.linux => AppPlatform.linux,
    TargetPlatform.android => AppPlatform.android,
    TargetPlatform.macOS => AppPlatform.macos,
    _ => AppPlatform.unknown,
  };
}

/// Release formats the project ships today.
const String distributionTargets = 'Windows · Linux (.deb, .rpm) · Android';
