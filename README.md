<p align="center">
  <img src="assets/branding/app_icon.png" width="120" alt="AmethystEcos icon" />
</p>

<h1 align="center">AmethystEcos</h1>

<p align="center">
  A local-first ecosystem platform for the devices on one Wi-Fi network.<br/>
  Windows · Linux (.deb, .rpm) · Android
</p>

---

## What AmethystEcos is

AmethystEcos lets devices on the same local network find each other, form
independent **ecosystems**, and talk in a private **Amethyst Table** chat for
each ecosystem. It needs no account, no cloud database, no external server and
no internet connection for its core functions.

One device can be in many ecosystems at once. Each ecosystem has its own
members, membership revision, invitations and chat history. Joining or changing
one ecosystem never changes another.

The app does not use Google OAuth, Supabase, cloud messaging or simulated
devices. Every device, connection, invitation and message comes from the local
runtime state.

## Core concepts

| Concept | Meaning |
| --- | --- |
| Device identity | A persistent Ed25519 key pair. The device ID is a 128-bit fingerprint of the public key, not an IP address or hostname. |
| Discovery | Each running app broadcasts a UDP beacon on port 45231 every 4 seconds. Beacons are untrusted hints. |
| Trust | Discovery does not grant access. Devices exchange signed frames after a public-key handshake, and membership only starts after an invitation is accepted. |
| Ecosystem | A named group with its own UUID, creator, revision, member list and chat history. |
| Invitation | An authenticated request for one device to join one ecosystem. It expires after 24 hours and can be accepted, declined, cancelled or ignored. |
| Amethyst Table | The chat for one ecosystem. Each ecosystem has its own table and local history. |
| Roles | The creator administers invitations, renames, member removal and deletion. Other devices are members. |

## Device identity

On first launch the app:

1. Loads or creates the operating system's application-support directory.
2. Generates an Ed25519 key pair and a persistent device ID.
3. Stores the private seed in the platform secure store through
   `flutter_secure_storage`:
   - Android: Keystore-backed encrypted storage (minSdk 24).
   - Windows: Windows Credential Manager / DPAPI path in the plugin.
   - Linux: Secret Service (libsecret). A running keyring daemon is required.
   - macOS: Keychain (project files are present, not a target in this pass).
4. Writes public metadata to `identity.json`: device ID, display name, platform,
   OS string, app version, protocol version, creation time, last-seen time and
   public key. The seed is never written to this file.
5. Persists app state in SQLite and starts the network listener.

If secure storage is unavailable, the app reports an error instead of writing
the private key to a plain file. Older installations that still have a `seed`
in `identity.json` are migrated once: the seed is moved into secure storage and
removed from the JSON file.

The device can be renamed in **Settings → This device → Rename**. Renaming does
not change the device ID, keys or ecosystems. The new name is saved and sent in
membership updates.

Identity does not depend on IP address, MAC address, hostname or SSID.
Reconnecting to Wi-Fi or restarting the app preserves it. Reinstalling the app
creates a new installation identity.

Structured identity fields:

- `device_id`, `device_name`, `platform`
- `device_public_key`, private key seed in secure storage
- `app_version`, `protocol_version`
- `first_registered_at` (`createdAt`), `last_seen_at`

## Network and discovery

### Transport

- **Discovery:** UDP IPv4 broadcast and per-interface directed broadcast on port
  45231. The beacon contains only the app tag, protocol version, device ID,
  display name, platform, OS string, TCP listener port and public key.
- **Connection:** TCP listener on an ephemeral port in each app instance.
- **Handshake:** the device with the lexicographically smaller device ID dials
  automatic (beacon-driven) connections, which prevents duplicate sockets. Both
  sides send a `hello` with their public key; the receiver checks that the key
  fingerprints to the claimed device ID, then both sides send a signed `auth`
  frame that includes a fresh X25519 ephemeral public key. A stalled handshake
  is closed after 10 seconds.
- **Session encryption:** both sides derive directional AES-256-GCM keys with
  HKDF-SHA256 from the X25519 shared secret. Every frame after `auth` is
  encrypted and authenticated. Replayed, reordered or modified ciphertext is
  rejected; the connection is closed on the first bad record.
- **Frames:** newline-delimited JSON. Every frame after `hello` carries type,
  sender ID, timestamp, random nonce, body and Ed25519 signature. Frames older
  than 5 minutes, with a reused nonce, or with a bad signature are rejected.
- **Manual connect:** `Devices → Connect by address` lets either device dial.
  The handshake and encryption are identical to beacon-driven connections.
- **Forwarding:** connected members relay valid messages to other connected
  members, so chat does not depend on the creator being online.

### Network interface diagnostics

`NetworkInfoService` enumerates local interfaces through `dart:io` and exposes
interface names, IPv4/IPv6 addresses and /24 broadcast hints. The Devices tab
and Settings show the current snapshot and an error if enumeration fails.
Discovery uses the same service for directed broadcast targets.

`dart:io` does not expose subnet masks, SSID, Wi-Fi association state or adapter
type. The app therefore does not claim to know them. Native Linux
(NetworkManager), Windows (WLAN API) and Android (ConnectivityManager/WifiManager/
NSD) adapters are identified as future platform work; the current transport
works on all three targets through sockets.

### Discovery fallback

If a router blocks broadcast, use **Devices → Connect by address** and enter the
other device's `host:port` (the listening port is shown in Settings). The
handshake and authentication are identical to beacon-driven connections.

The app does not scan subnets or send traffic outside the local network.

### Presence

A device stays in the known-device list after it goes offline. Known devices are
stored in SQLite and reload after a restart as offline hints. A device is only
shown online while recent discovery beacons or a live authenticated connection
prove it is reachable. Old known devices are pruned after 7 days.

## Invitations and pairing

Creating an ecosystem:

1. Generates a unique ecosystem ID (`eco_...`).
2. Adds the creator as the first member.
3. Creates one invitation per selected discovered device and sends it over a
   signed connection when available.
4. Shows the invitation as pending until the recipient answers.

An invitation includes invitation ID, ecosystem ID and name, inviter device ID
and name, target device ID, creation and expiry times, membership revision,
creator fields, a member snapshot and protocol version. The invitation frame is
signed by the inviter, so the recipient verifies the sender before showing it.

On the recipient, the invitation appears in **Invitations**. Accepting adds the
recipient to that one ecosystem and sends a signed `inviteAccept` frame. The
inviter verifies that the accepting device ID matches the inviter's target
before adding the member and broadcasting the new membership revision.

Invitation states are pending, accepted, declined/removed, cancelled and
expired. Pending invitations expire after 24 hours and are pruned. Accepted
invitations stay until the inviter confirms membership, so accepting while
offline can be resent after reconnect. Duplicate invitations for the same
ecosystem and device are ignored.

## Ecosystems

Each ecosystem stores:

- `ecosystem_id`, `ecosystem_name`
- `creator_device_id`, `creation_timestamp`
- `revision` (monotonic membership version)
- members (device ID, display name, platform, joined time)
- status derived from local membership and online presence
- schema/protocol version in the database and frames

The local device can create many ecosystems, join many ecosystems, leave one,
rename one it created, remove members (creator only), or delete one it created.
Membership changes from peers are accepted only from current members, only if
the creator and creation time match, and only if the revision is not older.
Only the creator's rename is accepted. Leaving or deleting one ecosystem
removes only that ecosystem's local data.

The shell lists all ecosystems with member counts, online members, unread
counts and pending invitations. Selecting an ecosystem opens its workspace and
its own Amethyst Table. Switching ecosystems never mixes messages because the
controller keys messages, indexes and caches by ecosystem ID and the database
stores an `ecosystem_id` on every message row.

The last opened ecosystem is stored in local settings and restored on the next
start. Switching happens from the in-app ecosystem list or the navigation rail;
each ecosystem keeps its own members, revision and Amethyst Table history.

Only the creator (administrator) can invite devices, add or remove members, or
rename and delete the ecosystem. Other devices are regular members. A membership
frame that changes the member set is accepted only from the creator. A regular
member may only publish its own display-name change.

## Amethyst Table and message synchronization

Every ecosystem has an independent table.

Message fields:

- `message_id` (random ID)
- `ecosystem_id`
- `sender_device_id`
- `sender_display_name` snapshot
- `message_type` (`text` today)
- `message_content`
- `created_at` (UTC epoch milliseconds internally, formatted locally)
- `sender_sequence_number` (`seq`, starting at 1 per sender per ecosystem)
- `protocol_version`
- delivery status (`queued`, `sent`, `delivered`)

Sending a message stores it in SQLite before any network send. It is shown
optimistically as queued or sent, then marked delivered when a member returns a
signed `ack`. Messages are rejected unless the sender is a current member of
that ecosystem, the protocol version matches, and the sequence number is valid.
A sender cannot reuse a sequence number for a different message ID.

Deduplication is idempotent by message ID, checked against the full local
message index in SQLite, not only the open page. A repeated message is not
stored again; it is acknowledged so the sender can stop retrying.

Synchronization on connect:

1. Both peers exchange `syncState` with the highest stored sequence number per
   sender for each shared ecosystem. Only shared ecosystems are listed.
2. For each sender where the peer reports a lower sequence than local data, the
   local device sends the missing messages in sequence order.
3. The exchange runs in both directions, so offline messages and missed history
   heal after reconnect.
4. Reconnecting peers also resend membership, pending/accepted invitations and
   queued messages.

Limits: there is no always-online relay. A message reaches an offline member
only when that member later reconnects to a device that kept the message. There
is no background delivery service.

## Local storage

SQLite is the database on Linux, Windows, macOS and Android, opened from the
application-support directory (`<app support>/amethystecos/amethystecos.db`).
It is never stored in the Git repository or source folders. The Chrome preview
uses an in-memory implementation because browsers cannot open the SQLite FFI
library; it does not persist across page reloads.

Schema version 1 contains:

- `settings` — local preferences as JSON values.
- `ecosystems` — id, name, creator, creation time, revision.
- `ecosystem_members` — per-ecosystem member rows with a composite key.
- `invitations` — all invitation states and membership snapshots.
- `messages` — message rows with indexes on `(ecosystem_id, created_at,
  message_id)` and `(ecosystem_id, sender_id, seq)`.
- `sync_cursors` — last sequence seen per ecosystem and sender.
- `known_devices` — previously seen devices for offline presence hints.
- `meta` — migration metadata.

Foreign keys are enabled with cascading deletes from ecosystems to members,
messages and sync cursors. Writes use transactions. Schema version is tracked
with `PRAGMA user_version`. Opening a database from a newer schema version
fails with a clear message instead of overwriting data.

On first open, legacy `state.json` and `messages/*.jsonl` files from the
earlier storage format are imported once into SQLite. Legacy message sequence
numbers are assigned per sender in file order. The old files are left untouched.

## Security and privacy

- Persistent Ed25519 identity; private seed in platform secure storage.
- Signed handshake proves the peer owns the advertised public key and device ID.
- The session is encrypted with X25519 + HKDF-SHA256 + AES-256-GCM using fresh
  ephemeral keys for every connection.
- Every post-handshake frame is signed, timestamp-checked and nonce-checked.
- Invitations require explicit acceptance; prior trust never grants membership
  in another ecosystem. An `inviteAccept` frame is honoured only when the
  receiving creator has a matching pending invitation for that device.
- Membership, invitation and message frames are authorized against local
  ecosystem membership at the controller/service layer, not only in the UI.
- Message protocol version and per-sender sequence numbers are validated.
- Input lengths are bounded by the frame size limit and message trimming.
- Listeners bind to all IPv4 interfaces on an ephemeral TCP port only while the
  app runs; discovery stops when the app is backgrounded.
- No Wi-Fi passwords are requested or stored.
- No analytics, telemetry, ads or external network calls are made by the core.
- The app treats "local network available" separately from "internet
  available"; it never checks for internet access to function.
- Private keys, chat bodies and identities are never sent to any external
  service.

## Supported platforms

| Platform | Status |
| --- | --- |
| Linux desktop | Target. Code paths exist; native build needs a Linux toolchain (see Limitations). |
| Windows desktop | Target. Code paths exist; build/run needs a Windows machine with Visual Studio. |
| Android | Target. Release APK builds with Android SDK 36 and JDK 17. Runtime on a physical device is not yet tested. |
| Chrome/web | UI preview only. Socket and SQLite/secure-storage native paths are not usable as a full local-network app in a browser. |

### Platform notes

**Android**

- Runtime permission: none beyond `INTERNET` for the current UDP broadcast +
  TCP design. The app does not use multicast sockets, so it does not declare
  `CHANGE_WIFI_MULTICAST_STATE` or acquire a `MulticastLock`.
- Local network discovery uses broadcast sockets. Android's network security
  configuration and manufacturer battery savers may restrict background
  sockets. The app is designed for foreground use and stops discovery when
  backgrounded.
- There is no background service, foreground service or wake lock yet. Do not
  expect incoming messages while Android has suspended the app.
- Android 13+ notification permission is not requested because notifications
  are in-app only.

**Linux**

- Secure storage needs a running Secret Service provider (GNOME Keyring,
  KWallet with secret service bridge, etc.) and `libsecret`.
- Discovery sends broadcast and directed broadcast. Firewalls that block UDP
  45231 prevent automatic discovery; use manual connect.
- NetworkManager/mDNS integration is not implemented.

**Windows**

- Secure storage uses the plugin's Windows credential adapter.
- Windows Defender Firewall may prompt for the app's TCP listener and UDP
  broadcast the first time it runs. Allow private networks only.
- Native build requires Visual Studio with the Desktop C++ workload; it cannot
  be produced from Linux.

## Architecture overview

Responsibilities stay below the UI:

```
lib/
├─ main.dart                    entry point
├─ app.dart                     MaterialApp, controller, lifecycle
├─ core/
│  ├─ constants/app_info.dart   name, tagline, version
│  ├─ formatting.dart           clock/date/expiry labels
│  ├─ platform/app_platform.dart platform enum + detection
│  └─ theme/                    colours and dark ThemeData
├─ data/
│  ├─ identity/
│  │  ├─ local_identity.dart    identity load/create, metadata, rename
│  │  └─ secret_store.dart      platform secure store + test store
│  ├─ models/                   ChatMessage, Ecosystem, member, Invitation, device
│  ├─ net/
│  │  ├─ protocol.dart          wire format, signing, replay guard
│  │  ├─ network_info.dart      interface enumeration, endpoint parsing
│  │  ├─ lan_discovery.dart     UDP beacons
│  │  ├─ peer_channel.dart      framed TCP channel
│  │  └─ lan_mesh.dart          handshake, sessions, send/broadcast, relay
│  └─ store/
│     ├─ repository_types.dart  AppRepository contract and shared models
│     ├─ app_repository.dart    conditional native/web selector
│     ├─ app_repository_io.dart SQLite schema, migrations, legacy import
│     └─ app_repository_web.dart in-memory browser preview store
├─ state/
│  └─ ecosystem_controller.dart single source of truth + EcosystemScope
├─ features/
│  ├─ splash/                   splash art and gate
│  ├─ shell/                    responsive navigation
│  ├─ ecosystems/               list, create sheet, detail, Amethyst Table
│  ├─ devices/                  radar, list, filters, invite/manual connect
│  ├─ invitations/              accept/decline/cancel
│  └─ settings/                 preferences, identity, rename, network info
└─ shared/widgets/              glass panel, buttons, shard, chips, layout
```

Service responsibilities are split as: identity + secure storage; network
interfaces; discovery; presence/known devices; pairing/trust in the controller
and protocol; connection manager (`LanMesh`); message transport (`PeerChannel`,
signed frames); repository/SQLite; synchronization in the controller; chat
service logic in the controller. No dependency-injection framework is used. The
controller is injected through `EcosystemScope`; tests construct it with a
temporary storage directory and a memory secret store.

Widgets never touch sockets, crypto or files directly. They read
`EcosystemScope.of(context)` and call the controller.

### Design system

The UI takes inspiration from an amethyst crystal: deep purple background,
lavender accents, translucent glass panels, faceted shard shapes, restrained
glows and a radar for discovery. It does not use Minecraft assets, logos or
textures.

| Token | Colour |
| --- | --- |
| Void | `#0A0716` |
| Amethyst deep | `#4A2792` |
| Amethyst | `#9B6BFF` |
| Amethyst light | `#D4BDFF` |
| Bloom | `#E47BFF` |
| Glint | `#7FE7F5` |

Motion can be turned off in Settings. Keyboard focus, Enter/Space activation
and semantics are present on custom buttons and navigation items. Desktop uses
a side rail and visible scrollbars; phones use a bottom bar with a badge.

## Requirements and dependencies

- Flutter 3.50 or newer (Dart 3.14). Material widgets come from `material_ui`.
- Linux: `clang`, `cmake`, `ninja`, GTK 3 development headers, libsecret
  development headers for `flutter_secure_storage_linux`.
- Windows: Visual Studio with Desktop C++ workload.
- Android: Android SDK with platforms 35 and 36, build-tools 36.0.0, NDK
  28.2, CMake 3.22.1 and JDK 17; a device or emulator. Min SDK 24.

| Dependency | Purpose | License / status |
| --- | --- | --- |
| `material_ui` | Material widgets for Flutter 3.50 | BSD, maintained |
| `cupertino_icons` | Icon fallback set | MIT |
| `cryptography` | Ed25519 keys, signing, verification, SHA-256 | Apache-2.0 |
| `path_provider` | OS application-support directory | BSD |
| `sqlite3` | SQLite FFI access with native asset build | MIT |
| `flutter_secure_storage` | OS secure key storage on Android/Windows/Linux/macOS | BSD-3-Clause |

No cloud, auth or analytics packages are present.

## Development setup and commands

```bash
flutter pub get
flutter doctor -v
flutter devices
flutter run -d linux
flutter run -d android
flutter run -d chrome      # UI preview only
flutter run -d windows     # on Windows
```

Windows commands (PowerShell on a Windows host with Visual Studio):

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

## Build commands

```bash
flutter build linux --release        # build/linux/x64/release/bundle/
flutter build apk --release          # build/app/outputs/flutter-apk/
flutter build appbundle --release    # Play Store bundle
flutter build windows --release      # on Windows: build/windows/x64/runner/Release/
flutter build web --release          # build/web
```

### Android release signing

Local release builds use the debug keystore when no signing config is present.
To sign a store build, create `android/key.properties` (git-ignored):

```properties
storeFile=/absolute/path/to/upload-keystore.jks
storePassword=***
keyAlias=upload
keyPassword=***
```

### Linux packages

```bash
flutter build linux --release
nfpm package -f packaging/linux/nfpm.yaml -p deb
nfpm package -f packaging/linux/nfpm.yaml -p rpm
```

`nfpm` writes `amethystecos_0.2.0_amd64.deb` and `.rpm` with the desktop entry
and icon.

## Testing

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

The test suite covers:

- Identity creation, persistence, renaming, secure seed storage and legacy seed
  migration.
- Signed frame verification, tamper rejection, wrong-key rejection, replay and
  stale-frame rejection.
- Manual connection from either device ID, rejection of a forged invitation
  acceptance, rejection of a non-creator membership change and member rename
  propagation.
- SQLite state/message persistence, duplicate suppression, chronological order,
  pagination, sequence metadata, cascading delete, legacy import and known
  device persistence.
- Loopback two-controller integration: authenticated connection, invitation,
  acceptance, membership, message, ack and restart persistence.
- Offline message sync after reconnect without duplicates.
- UDP beacon discovery between two meshes on loopback, automatic authenticated
  connection, encrypted frames in both directions, and discovery pause/resume.
- Manual connection from the larger device ID, rejection of forged invitation
  acceptance and non-creator membership changes, member rename propagation and
  last-opened-ecosystem restore.
- Widget layout on desktop and 360 px phone sizes, create-ecosystem flow and
  every destination.

There is no physical two-device test in this repository environment; see
Limitations.

## Permissions

**Android manifest:** only `android.permission.INTERNET`. This covers the UDP
broadcast discovery socket and TCP listener used today. No location, Wi-Fi
state, multicast or notification permissions are declared.

**Firewall:** allow private-network inbound TCP for the app's listener and UDP
45231 if automatic discovery is needed.

## Current implementation status

Fully implemented in code and covered by automated tests:

- Persistent Ed25519 identity with device ID as public-key fingerprint.
- OS secure storage for the private seed, with legacy file migration.
- Device rename without identity change.
- SQLite database with schema versioning, transactions, foreign keys, indexes
  and one-time legacy import.
- Known-device persistence and offline presence hints.
- UDP broadcast discovery with directed broadcast per interface and diagnostics.
- Manual `host:port` connect fallback.
- Signed TCP handshake, per-frame signatures, nonce replay guard and freshness
  checks.
- Ecosystem create, invite, accept, reject, cancel, rename, member removal,
  leave, delete and membership revision rules.
- Multiple simultaneous ecosystems with independent membership and chat history.
- AES-256-GCM session encryption with fresh X25519 keys per connection.
- Amethyst Table send/receive, sender names, timestamps, delivery acks, local
  persistence, pagination, idempotent deduplication.
- Last opened ecosystem restored after a restart.
- Per-sender sequence numbers, SQLite sync cursors, `syncState` exchange and
  missing-message catch-up after reconnect.
- Message relay to other connected members.
- Responsive desktop/mobile UI, keyboard focus, motion setting, network
  diagnostics and device rename UI.
- Android release APK build (`flutter build apk --release`, debug-signed local
  build) and web compile check.

Implemented in code but not fully verified in this environment:

- Native Linux desktop runtime and build.
- Android runtime: permissions, backgrounding, lifecycle and safe-area
  behavior on a physical device.
- Windows build and runtime.
- Real two-device LAN discovery/invite/chat flow.

Not implemented:

- mDNS/DNS-SD advertising or Android NSD discovery.
- Native Wi-Fi state, SSID, subnet mask or adapter-type APIs.
- QR-code connection assistance.
- Background execution/foreground service on Android.
- Attachment, image or file messages; typing indicators; read receipts beyond
  delivery ack.
- Physical-device hardware testing.

## Known limitations and remaining platform checks

- **Native build coverage in this environment:** the release APK was built on
  a Windows host with Android SDK 36 and JDK 17. `flutter build windows
  --release` could not run because Visual Studio with the Desktop C++ workload
  is not installed on this host. `flutter build linux --release` was not run
  here because the host is Windows. Automated tests run on the host Dart/Flutter
  VM; the web build is checked for compile compatibility only.
- **Web is a preview:** browsers cannot bind UDP/TCP sockets or open the SQLite
  native asset used here, so the web build uses an in-memory store and cannot
  persist, discover or sync. Web is retained only as a UI preview.
- **Discovery scope:** IPv4 broadcast on one LAN. Routers with client isolation,
  broadcast filtering or separate subnets/VLANs will not discover each other.
  There is no mDNS, relay or internet fallback.
- **Android backgrounding:** discovery pauses when hidden; sockets may be
  suspended by the OS. Reliable use is foreground only.
- **Offline delivery:** no always-online relay. A disconnected member gets
  missed messages after reconnecting to a member that retained them.
- **Linux secure storage:** requires a running Secret Service keyring. Without
  one the app shows a secure-storage error and does not create a plaintext key.
- **Windows firewall:** inbound listener may need a private-network firewall
  allowance on first run.
- **SSID/subnet:** not available through `dart:io`; shown diagnostics are
  limited to interface names and addresses.
- **Roles:** creator/member only; no transfer of ownership or admin promotion.
- **Testing gaps:** no emulator/device tests, no OS-level firewall tests, no
  physical two-device run, no network interruption test outside loopback.

## Roadmap

- [x] Persistent identity and secure seed storage
- [x] SQLite persistence with migrations and legacy import
- [x] UDP discovery, signed framing and authenticated loopback flow
- [x] Invite-only ecosystems with independent Amethyst Table chat
- [x] Per-sender sequence sync and offline catch-up
- [x] Manual connect fallback and network diagnostics
- [ ] mDNS/DNS-SD and Android NSD discovery adapters
- [ ] Native Wi-Fi/subnet information on Linux, Windows and Android
- [x] Persist last selected ecosystem (local read positions still in memory)
- [ ] Persist per-ecosystem read positions
- [ ] Foreground/background delivery strategy for Android
- [ ] File and image sharing inside an ecosystem
- [x] Android release APK build
- [ ] Physical device verification on Linux, Windows and Android

## Branding

Launcher icons come from the in-app painter. After changing
`AmethystShardPainter` or `AppIconPainter`:

```bash
flutter test tool/generate_branding_test.dart
```

That rewrites the Android mipmaps, Windows `.ico`, Linux/PNG branding icon and
web icons.

## License

MIT. Not affiliated with Mojang or Microsoft.
