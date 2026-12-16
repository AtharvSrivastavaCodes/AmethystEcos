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

AmethystEcos connects the devices on a local network without an account, a
server or an internet connection. One device creates an **ecosystem**, invites
other devices into it, and every ecosystem gets its own private **Amethyst
Table** conversation.

Membership is per ecosystem. Being on the same Wi-Fi, or having paired before,
never grants access: a device joins only by accepting an invitation.

This is now a working local-first app, not a UI mock. Discovery, identity,
invitations and chat are real; see [Architecture](#architecture) for the
boundaries and [Limitations](#limitations) for what is not built yet.

## Features

- **Real LAN discovery** — UDP broadcast beacons on port 45231, no internet,
  no cloud and no continuous background scanning.
- **Persistent device identity** — an Ed25519 key pair created once per
  installation. The device ID is the fingerprint of the public key, so an IP
  address is never treated as identity.
- **Signed transport** — newline-delimited JSON over TCP, every frame signed.
  Tampered, replayed and stale frames are rejected.
- **Independent ecosystems** — a device can be in any number of ecosystems;
  each has its own members, revision and conversation.
- **Invitations** — unique IDs, 24-hour expiry, cancel, decline, dedupe,
  persisted across restarts, and resent when the peer reconnects.
- **Amethyst Table** — one isolated chat per ecosystem with sender, timestamp,
  delivery acks, offline queue/retry, duplicate suppression and paginated
  history (60 messages per page).
- **Local persistence** — identity seed, ecosystems, invitations and settings
  in JSON; messages in an append-only JSONL log per ecosystem.
- **Responsive shell** — glass side rail on desktop, bottom bar on phones.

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

Dark glass morphism, soft depth and smooth motion: frosted panels, light
borders, a drifting backdrop, a rotating crystal and a radar sweep. Motion is a
setting, not a hard-coded effect.

The logo is painted in Dart (`AmethystShardPainter`), so it stays crisp at any
size; launcher icons are generated from the same painter.

## Screens

| Screen | What it shows |
| --- | --- |
| Splash | The shard forms while identity and storage load |
| Ecosystems | Every ecosystem on this device, online members, unread counts, new-ecosystem flow |
| Devices | Radar, status filters, the devices found on this Wi-Fi, invite action |
| Invitations | Incoming invitations with accept/decline, and sent invitations with cancel |
| Ecosystem detail | Members, pending invites, rename/remove/leave/delete, link to its table |
| Amethyst Table | That ecosystem's conversation, delivery state, older-history loading |
| Settings | Scan-on-open, motion, in-app notification banners, local identity and build info |

## Requirements

- Flutter 3.50 or newer (Dart 3.14). Material widgets come from the
  `material_ui` package that ships with it (`package:flutter/material.dart` is
  deprecated in 3.50).
- Windows: Visual Studio with the Desktop C++ workload
- Linux: `clang`, `cmake`, `ninja`, GTK 3
- Android: Android SDK 36+, a device or emulator

## Run

```bash
flutter pub get
flutter run -d windows     # or: linux, android
```

Two instances on the same network are enough to try the full flow: create an
ecosystem on one, invite the other, accept, and open the Amethyst Table.

## Build

```bash
flutter build windows --release        # build/windows/x64/runner/Release/
flutter build linux --release          # build/linux/x64/release/bundle/
flutter build apk --release            # build/app/outputs/flutter-apk/
flutter build appbundle --release      # Play Store bundle
flutter build web --release            # UI preview in a browser
```

### Android release signing

Release builds use the debug keystore when no signing config is present, so
local builds work out of the box. To sign a store build, create
`android/key.properties` (already git-ignored):

```properties
storeFile=/absolute/path/to/upload-keystore.jks
storePassword=***
keyAlias=upload
keyPassword=***
```

The Gradle script picks it up automatically for `flutter build apk` and
`flutter build appbundle`.

### Linux packages

The release bundle plus `packaging/linux/` produce both package formats:

```bash
flutter build linux --release
nfpm package -f packaging/linux/nfpm.yaml -p deb
nfpm package -f packaging/linux/nfpm.yaml -p rpm
```

`nfpm` (GoReleaser) writes `amethystecos_0.2.0_amd64.deb` and `.rpm`. The
desktop entry and the 512 px icon are included.

## Architecture

```
lib/
├─ main.dart                    # entry point
├─ app.dart                     # MaterialApp, controller, lifecycle
├─ core/
│  ├─ constants/app_info.dart   # name, tagline, version
│  ├─ formatting.dart           # clock/date/expiry labels
│  ├─ platform/                 # platform enum + detection
│  └─ theme/                    # colours and the dark ThemeData
├─ data/
│  ├─ identity/                 # Ed25519 identity, seed persistence
│  ├─ models/                   # Ecosystem, member, invitation, device, message
│  ├─ net/
│  │  ├─ protocol.dart          # wire format, signing, replay guard
│  │  ├─ lan_discovery.dart     # UDP beacons
│  │  ├─ peer_channel.dart      # framed TCP channel
│  │  └─ lan_mesh.dart          # handshake, sessions, send/broadcast
│  └─ store/app_repository.dart # state JSON + append-only message log
├─ state/
│  └─ ecosystem_controller.dart # single source of truth + EcosystemScope
├─ features/
│  ├─ splash/                   # splash art and gate
│  ├─ shell/                    # responsive navigation
│  ├─ ecosystems/               # list, create sheet, detail, Amethyst Table
│  ├─ devices/                  # radar, list, device actions, invite sheet
│  ├─ invitations/              # accept/decline/cancel
│  └─ settings/                 # preferences, identity, about
└─ shared/widgets/              # glass panel, buttons, shard, chips, layout
```

Rules of thumb:

- Widgets never touch sockets, crypto or files. They read
  `EcosystemScope.of(context)` and call the controller.
- A feature owns its `presentation/` folder and private widgets; shared pieces
  live in `lib/shared/widgets/`.
- Colours and text styles come from `core/theme/` — no raw hex values in
  feature widgets.

### Networking

1. **Discovery** — each device broadcasts a beacon every 4 seconds on UDP port
   45231 containing its device ID, name, platform, OS and the ephemeral TCP port
   it listens on. Peers time out after 15 seconds of silence. Discovery is
   stopped when the app goes to the background and restarted when it resumes.
2. **Handshake** — the device with the lexicographically smaller ID always
   dials, so two devices never open duplicate connections. Both sides exchange
   a `hello` with their public key, then prove the key by signing an `auth`
   frame. A hello whose device ID is not the SHA-256 fingerprint of its key is
   refused.
3. **Frames** — after authentication every frame carries type, sender, a
   millisecond timestamp, a random nonce, a JSON body and an Ed25519 signature.
   Frames older than five minutes, with a reused nonce, or with a bad signature
   are dropped.
4. **Messages** — `msg` frames are persisted before they are acknowledged.
   `ack` marks a sent message as delivered. If a peer is disconnected the
   message stays queued and is retried when that peer reconnects.

The controller handles `invite`, `inviteAccept`, `inviteReject`, `inviteCancel`,
`membership`, `removed`, `leave`, `ecosystemDeleted`, `msg` and `ack`.

### Identity and trust

The Ed25519 seed is stored in `identity.json` in the app support directory and
never leaves the device. Only the public key is shared. The 128-bit device ID
(`DeviceCrypto.fingerprint`) ties every frame to that key, so a spoofed IP
address or beacon cannot impersonate a device.

Invitations carry a snapshot of the ecosystem (name, revision, members) and are
valid for 24 hours. Expired invitations are pruned; accepted invitations are
kept until the inviter confirms membership, which allows a peer to resend them
after a restart. Membership changes are only accepted from current members.

### Persistence

- `identity.json` — seed, device ID, name, platform, OS.
- `state.json` — ecosystems, invitations and UI settings. Writes are queued and
  atomic (temp file + rename).
- `messages/<ecosystemId>.jsonl` — append-only history, one message per line.
  Duplicate lines after a crash are ignored on read.

Delivery status is currently kept in memory; history and membership survive a
restart. There is no database dependency.

## Checks

```bash
flutter analyze
flutter test
```

The test suite covers identity persistence and reload, frame signing and
tamper/replay/stale rejection, the app shell on desktop and phone sizes
(including an ecosystem card on a 360 px phone), and a two-controller loopback
flow: invite → accept → membership → message → ack → restart persistence.

## Limitations

- This repository is developed and verified on Linux with `flutter analyze`,
  `flutter test` and `flutter build web`. The Linux desktop build needs
  `clang` and the GTK 3 development headers, the Android build needs the
  Android SDK/NDK, and the Windows build needs Visual Studio with the Desktop
  C++ workload; builds for those targets must be produced on a machine with
  the matching toolchain, and runtime behavior on Android/Windows hardware has
  not been exercised here.
- The web build is kept as a UI preview. Browsers cannot bind UDP/TCP sockets
  or access the application-support directory used by `dart:io`, so discovery,
  persistence and chat are unavailable on web and the app shows a startup
  notice there. Use Linux, Windows or Android for the full local-network flow.
- Discovery is IPv4 broadcast on one LAN. Networks that block broadcast, or
  devices on different subnets/VLANs, will not see each other; there is no relay
  or internet fallback.
- Conversations are text only. There is no attachment, typing indicator or
  read receipt beyond the delivery ack.
- Messages are queued only for already-connected retries; very old undelivered
  messages are retried on the next connection but there is no background
  delivery service.
- There is no account system or cloud sync by design.

## Roadmap

- [x] UDP discovery with signed TCP transport
- [x] Persistent device identity and invite-only ecosystems
- [x] Per-ecosystem Amethyst Table with acks and local history
- [ ] Background delivery and reconnect backoff tuning
- [ ] File and image sharing inside an ecosystem
- [ ] Per-device shard themes and localisation
- [ ] Optional Supabase boundary for cross-network sync (not built)

## Branding

Launcher icons come from the in-app painter. After changing
`AmethystShardPainter` or `AppIconPainter`:

```bash
flutter test tool/generate_branding_test.dart
```

That rewrites the Android mipmaps, the Windows `.ico`, the Linux/PNG branding
icon and the web icons.

## License

MIT. Not affiliated with Mojang or Microsoft.
