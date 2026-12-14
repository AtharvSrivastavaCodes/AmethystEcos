<p align="center">
  <img src="assets/branding/app_icon.png" width="120" alt="AmethystEcos icon" />
</p>

<h1 align="center">AmethystEcos</h1>

<p align="center">
  Grow a local device ecosystem from the devices on one Wi-Fi network.<br/>
  Windows · Linux (.deb, .rpm) · Android
</p>

---

## What this is

AmethystEcos turns the machines on your Wi-Fi into one small ecosystem. A host
device finds the other shards on the network and shows them as a live
constellation: who is online, how strong the signal is, and how they connect.

This repository is the **base app**: the whole shell, design system, state layer
and navigation are finished and ready to grow. Discovery runs on a simulated
service so the app is usable today. Replace that one service with a real
transport and the UI keeps working.

## Design

The look comes from a Minecraft amethyst shard:

| Token | Colour | Use |
| --- | --- | --- |
| Void | `#0A0716` | App background |
| Amethyst deep | `#4A2792` | Crystal shadow, glows |
| Amethyst | `#9B6BFF` | Primary accent, focus |
| Amethyst light | `#D4BDFF` | Icons, labels |
| Bloom | `#E47BFF` | Secondary accent |
| Glint | `#7FE7F5` | Live / scanning states |

The style mixes **dark glass morphism** with **soft depth** and **smooth
motion**: frosted panels, light borders, a drifting amethyst backdrop, a
rotating crystal orbit and a radar sweep. Motion is a setting, not a hard-coded
effect.

The logo is painted in Dart (`AmethystShardPainter`), not a bitmap, so it stays
crisp at any size. The launcher icons are generated from the same painter.

## Screens

| Screen | What it shows |
| --- | --- |
| Splash | The shard forms, then the shell fades in |
| Overview | Network health, host, metrics, quick actions, recent devices |
| Devices | Radar scan, filters, full device list, detail sheet |
| Ecosystem | Constellation map of the host and every linked device |
| Settings | Scan, motion and notification preferences, ecosystem info |

The shell is responsive: a glass side rail on desktop, a bottom bar on phones.

## Requirements

- Flutter 3.50 or newer (Dart 3.14). Material widgets come from the
  `material_ui` package that ships with it (`package:flutter/material.dart` is
  deprecated in 3.50).
- Windows: Visual Studio with the Desktop C++ workload
- Linux: the usual Flutter Linux toolchain (`clang`, `cmake`, `ninja`, GTK 3)
- Android: Android SDK 36+, a device or emulator

## Run

```bash
flutter pub get
flutter run -d windows     # or: linux, android
```

## Build

```bash
flutter build windows --release        # build/windows/x64/runner/Release/
flutter build linux --release          # build/linux/x64/release/bundle/
flutter build apk --release            # build/app/outputs/flutter-apk/
flutter build appbundle --release      # Play Store bundle
```

### Linux packages

The release bundle plus `packaging/linux/` produce both package formats:

```bash
flutter build linux --release
nfpm package -f packaging/linux/nfpm.yaml -p deb
nfpm package -f packaging/linux/nfpm.yaml -p rpm
```

`nfpm` (GoReleaser) writes `amethystecos_0.1.0_amd64.deb` and `.rpm`. The
desktop entry and the 512 px icon are already included.

## Project structure

```
lib/
├─ main.dart                    # entry point
├─ app.dart                     # MaterialApp, controller, launch flow
├─ core/
│  ├─ constants/app_info.dart   # name, tagline, version
│  ├─ platform/                 # platform enum + detection
│  └─ theme/                    # colours and the dark ThemeData
├─ data/
│  ├─ models/                   # Ecosystem, EcosystemDevice
│  └─ services/                 # discovery contract + simulated transport
├─ state/
│  └─ ecosystem_controller.dart # ChangeNotifier + InheritedNotifier scope
├─ features/
│  ├─ splash/                   # splash art and gate
│  ├─ shell/                    # responsive navigation
│  ├─ dashboard/                # overview page
│  ├─ devices/                  # list, radar, detail sheet
│  ├─ ecosystem/                # constellation map
│  └─ settings/                 # preferences and about
└─ shared/widgets/              # glass panel, buttons, shard, chips, layout
```

Rules of thumb:

- A feature owns its `presentation/` folder and its private widgets.
- Anything used by two features goes to `lib/shared/widgets/`.
- Colours, spacing and text styles come from `core/theme/` — no raw hex values
  in feature widgets.
- No widget talks to a transport. Widgets read `EcosystemScope.of(context)`.

## Wiring real discovery

1. Implement `DeviceDiscoveryService`
   (`lib/data/services/device_discovery_service.dart`) with mDNS
   (`_amethyst._udp`), UDP broadcast or a socket handshake.
2. Emit `DiscoveryEvent.deviceFound`, `deviceLost`, `scanStarted` and
   `scanFinished` through `events`.
3. Pass your service to the controller in `app.dart`:

```dart
late final EcosystemController _controller = EcosystemController(
  discoveryService: MdnsDiscoveryService(),
);
```

The radar, lists, map and dashboard update automatically. Add persistence the
same way: a repository behind the controller.

## Branding

Launcher icons come from the in-app painter. After changing
`AmethystShardPainter` or `AppIconPainter`:

```bash
flutter test tool/generate_branding_test.dart
```

That rewrites the Android mipmaps, the Windows `.ico`, the Linux/PNG branding
icon and the web icons.

## Checks

```bash
flutter analyze
flutter test
```

## Roadmap

- [ ] Real mDNS/UDP discovery and pairing
- [ ] Device actions: wake, message, share files
- [ ] Saved ecosystems and settings persistence
- [ ] Per-device shard themes
- [ ] Localisation

## License

MIT. Not affiliated with Mojang or Microsoft.
