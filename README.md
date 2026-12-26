<p align="center">
  <img src="assets/branding/app_icon.png" width="120" alt="Amethyst Ecos icon" />
</p>

<h1 align="center">Amethyst Ecos</h1>

<p align="center">
  A local-first ecosystem platform for the devices on one Wi-Fi network.<br/>
  Windows · Linux (.deb, .rpm) · Android
</p>

<p align="center">
  <strong>Cause with us you live the future.</strong>
</p>

<p align="center">
  Amethyst Ecos is not just an application. It is an ecosystem built around
  connected devices, people and possibilities.
</p>

---

## What Amethyst Ecos is

Amethyst Ecos lets devices on the same local network find each other, form
independent **ecosystems**, and talk in a private **Amethyst Table** chat for
each ecosystem. It needs no account, no cloud database, no external server and
no internet connection for its core functions.

Members can also share files inside a table and download them on any connected
member device over the same encrypted local connection. Shared files never
leave the local network and need no cloud storage.

One device can be in many ecosystems at once. Each ecosystem has its own
members, membership revision, invitations, chat history and shared files.
Joining or changing one ecosystem never changes another.

The app does not use Google OAuth, Supabase, cloud messaging or simulated
devices. Every device, connection, invitation and message comes from the local
runtime state.

## Highlights in this update

- **Brand identity:** the official tagline is shown on the splash screen, in
  onboarding, in the application information section and in select empty
  states, with a subtle shard-inspired animation.
- **Android sharing:** Amethyst Ecos now uses `launchMode="singleTask"` so a
  shared file reaches the running app instead of opening a second instance.
- **Standard Downloads:** received files on Android, Windows and Linux are saved
  in the operating system's standard Downloads folder instead of an app folder.
- **Native notifications:** ecosystem, message and file events can show native
  system notifications on Android, Windows and Linux, with a matching in-app
  Amethyst toast.
- **Open shared files from the table:** clicking a file in Amethyst Table opens
  it with the default app, downloading it to Downloads first when needed.
- **Device removal:** a device can be removed from the Devices screen and is
  blocked from reconnecting with old credentials.
- **Delivery and read receipts:** outgoing messages show a clock, two grey
  ticks, one blue tick or two blue ticks based on per-recipient receipts.
- **Fluid Amethyst Table background:** a continuous, seamless water-like
  animation replaces the resetting loop, and the chat scrollbar is anchored to
  the far-right edge.
- **Windows responsiveness:** file hashing runs off the UI isolate, async file
  I/O is used for downloads, and shutdown has a bounded wait.

## Notifications and background execution

Notifications are local only. No push service or cloud account is involved.
The app process must be running to produce a notification. Background mode
keeps that process and its local network engine alive; it does not create a
cloud messaging path.

### Notification pipeline

All events go through one notification engine (`lib/data/notifications/`):

1. Event detection in the network, file and ecosystem handlers.
2. Notification event creation with a unique key, category, title, body and
   route.
3. Central processing: category filter, deduplication, permission check and a
   serialized delivery queue with bounded retries.
4. In-app Amethyst toast plus the native system surface.
5. Platform delivery through the Android NotificationManager, the Windows
   tray balloon or the Linux freedesktop notification daemon.

Application state is always updated before a notification is raised. A
blocked, unavailable or failed notification never loses a message,
invitation, file transfer or membership change. The user's own actions do not
notify the user. Duplicate events are collapsed: unique event IDs are
delivered once per process and presence events use a short cooldown so a
temporary Wi-Fi drop does not spam the user.

Events that raise a notification when **Notifications** is enabled in
Settings:

| Category | Events |
| --- | --- |
| Messages | New message or shared file in an Amethyst Table that is not the visible foreground content. Messages arriving while the app is hidden, after reconnect or during background sync. |
| Ecosystem invitations | New invitation; invitation accepted (inviter); declined; cancelled; expired. |
| Device activity | An ecosystem device connects, disconnects or becomes unavailable. Flapping is collapsed by a cooldown. |
| File sharing | New shared file; transfer started; download complete and saved to Downloads; transfer failure. |
| Ecosystem activity | Member joins, member leaves, removal from an ecosystem, ecosystem deleted by its creator. |

Messages that arrive while the app is in the background are never marked as
read and keep counting as unread until the table is actually open in the
foreground.

Each category can be turned off in **Settings → Notifications** without
disabling the underlying functionality.

### First-launch preference

On first launch, after the device name step, onboarding asks **Keep Amethyst
Ecos Connected** with two choices:

- **Enable Background Mode** — desktop: start automatically at sign-in and
  keep running after the window is closed. Android: keep the local network
  connection active with a small ongoing notification.
- **Not Now** — do not register automatic startup. A manually opened desktop
  app still keeps running in the background after its window is closed.

The choice is stored in local settings and is not asked again. Existing
users get the same screen once after an upgrade. Both preferences can be
changed later in **Settings → Background Mode** and **Settings →
Notifications**.

### Desktop background behaviour (Linux and Windows)

- Closing the window hides it; the process, Flutter engine, discovery, TCP
  listener, peer connections, file transfers and notification listeners stay
  active.
- A system tray icon provides **Open Amethyst Ecos**, the current connection
  status and **Exit Amethyst Ecos**.
- **Exit** flushes local state and terminates the process completely.
- Automatic startup is separate from background execution:
  - Linux: XDG autostart entry `~/.config/autostart/amethystecos.desktop`
    that runs the app with `--background`.
  - Windows: current-user Registry Run value `Amethyst Ecos` that runs the
    app with `--background`.
  - When automatic startup is off, no entry is created and the app is never
    started at login or reboot. A manually launched app still keeps running
    after its window is closed.

How to launch, reopen and exit on desktop:

- Launch: start **Amethyst Ecos** normally (menu, launcher or executable).
- Reopen after closing the window: click the Amethyst Ecos tray icon, or use
  the tray menu item **Open Amethyst Ecos**. On Windows, clicking the balloon
  notification also reopens the window.
- Exit completely: choose **Exit Amethyst Ecos** in the tray menu. Closing the
  window with X only hides it.

### Android background behaviour

Android has no desktop tray. Instead:

- Notifications use separate NotificationManager channels: Messages,
  Ecosystem invitations, Device activity, File sharing and Ecosystem
  activity, and a dedicated monochrome status-bar icon.
- Enabling Background Mode starts an optional `connectedDevice` foreground
  service with a low-importance ongoing notification. It keeps the process
  eligible for local network work while other apps are used. The service
  returns `START_NOT_STICKY`: Android does not restart it without the Flutter
  engine, so its notification never claims to be receiving while no engine
  exists.
- Not enabling it does not prevent normal background processing while
  Android allows it. Android may stop the app to save battery.
- Android has no supported automatic startup at boot in this app.
- A force-stop, or a strict battery manager, always stops background
  processing. No local-only app can receive messages while its process is
  force-stopped.

### Platform notifications

| Platform | Native surface | Click behaviour |
| --- | --- | --- |
| Android | `NotificationManager` channels per category, `POST_NOTIFICATIONS` requested when notifications or background mode are enabled | Opens the relevant invitation, ecosystem, Amethyst Table or tab |
| Windows | Tray icon and balloon through `Shell_NotifyIcon` in the runner | Clicking the tray icon or balloon reopens the window; a balloon click also forwards its route to Dart. Windows does not report Focus Assist/permission state, so Settings shows **Not verified** and still attempts delivery |
| Linux | `org.freedesktop.Notifications` over the session D-Bus in the runner (calls run off the GTK main thread), with `notify-send` fallback when the native channel is missing | The `default` action opens the window and forwards the route to Dart |

When the operating system blocks notifications, Settings shows **Blocked by
system** and explains how to allow them; it never reports notifications as
enabled. When no Linux notification daemon or system tray is available, the
app keeps working and explains the limitation in Settings.

## Device removal

The Devices screen offers **Remove device** in a device's action sheet, after a
confirmation dialog that names the device.

- The device is removed from this app's device list and its connection is
  closed immediately.
- The device is blocked from reconnecting with its old credentials, also after
  a restart, and pending invitations with it are dropped.
- Ecosystems created by this device also remove it as a member and announce
  the new membership revision to the remaining members.
- Chat history, shared files and ecosystems created by other devices are not
deleted. Data on the removed device is never touched.
- The current device cannot be removed.

## Message delivery and read receipts

Each outgoing message stores its sender-side recipient snapshot and shows:

| State | Meaning | Indicator |
| --- | --- | --- |
| Sending / not delivered | No complete delivery acknowledgement yet | Small clock |
| Delivered | Every intended recipient acknowledged delivery | Two grey ticks |
| Seen (partial) | At least one active intended recipient viewed the message in the open table | One blue tick |
| Seen by everyone | Every active intended recipient viewed it (a one-to-one chat reaches this with its single recipient) | Two blue ticks |

The sender is excluded from the recipient set. Recipients are snapshotted when
the message is sent, and `seenAll` considers only the snapshot members who are
still active in the ecosystem, so a removed member cannot block the state. A
message is marked seen only when the table is actually open, topmost on the
route stack and the app is focused; background sync alone never sends a read
receipt. Delivery acks and read receipts are authenticated with the author's
Ed25519 key, relayed through connected members when the author is not a direct
neighbour, and applied from the repository even when the sender's table page
is not loaded. Read marking and unread counts use the repository rather than
the newest page. Delivery acks and read receipts are resent after a reconnect
so an offline sender learns the current state. Unknown frames are ignored, so
older builds keep working.

The messages table stores `delivered_to`, `read_by`, `recipients` and (schema
version 3) `origin_sig`, the author signature carried with relayed message
metadata. Version 1 and 2 databases are migrated in place with `ALTER TABLE`;
no data is dropped.

## Core concepts

| Concept | Meaning |
| --- | --- |
| Device identity | A persistent Ed25519 key pair. The device ID is a 128-bit fingerprint of the public key, not an IP address or hostname. |
| Discovery | Each running app broadcasts a UDP beacon on port 45231 every 4 seconds. Beacons are untrusted hints. |
| Trust | Discovery does not grant access. Devices exchange signed frames after a public-key handshake, and membership only starts after an invitation is accepted. |
| Ecosystem | A named group with its own UUID, creator, revision, member list and chat history. |
| Invitation | An authenticated request for one device to join one ecosystem. It expires after 24 hours and can be accepted, declined, cancelled or ignored. |
| Amethyst Table | The chat for one ecosystem. Each ecosystem has its own table, local history and shared attachments. |
| Attachment | A file message inside one table. It carries metadata in the chat; the real bytes move in chunks over the authenticated peer connection when a member downloads it. |
| Roles | The creator administers invitations, renames, member removal and deletion. Other devices are members. |

## Device identity

On first launch the app:

1. Loads or creates the operating system's application-support directory.
2. Generates an Ed25519 key pair and a persistent device ID.
3. Stores the private seed in the platform secure store:
   - Android: Keystore-backed encrypted storage via `flutter_secure_storage`
     (minSdk 24).
   - Windows: Windows Credential Manager / DPAPI via
     `flutter_secure_storage_windows`.
   - Linux: Secret Service (libsecret) through the app's own native channel
     `io.amethystecos/secure_store` (see `linux/runner/secure_store_channel.cc`).
     Items are cached per key in the default keyring collection. The app uses
     any running Secret Service provider, tries D-Bus activation, and starts an
     installed provider through its standard systemd user unit. If no provider
     is usable, it keeps the seed in an encrypted local store (AES-256-GCM with
     a random per-installation key, files mode 0600) so the app still starts.
     The seed is never stored in plain text. When a keyring becomes available,
     the seed is moved into it and the fallback is removed. If an existing
     keyring-backed identity cannot be read, the app shows the reason and a
     **Try again** button instead of creating a replacement identity. Data from
     older releases in the previous single-item format is read once and migrated.
   - macOS: Keychain (project files are present, not a target in this pass).
4. Writes public metadata to `identity.json`: device ID, display name, platform,
   OS string, app version, protocol version, creation time, last-seen time and
   public key. The seed is never written to this file.
5. Persists app state in SQLite and starts the network listener.

The private seed is never written to a plain file. On Linux, if no desktop
keyring is available, it is sealed in `device_secrets.dat` next to
`identity.json`, protected by `device_secrets.key` (both mode 0600). A
temporary keyring failure never creates a new identity. Older installations
that still have a `seed` in `identity.json` are migrated once: the seed is
moved into secure storage and removed from the JSON file.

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
- **Connection:** TCP listener on port 45232, with a fallback to an ephemeral
  port if 45232 is already in use; the actual port is advertised in beacons.
- **Handshake:** the device with the lexicographically smaller device ID dials
  automatic (beacon-driven) connections first. If that direction cannot
  connect, the larger ID dials after a short delay, so a device behind an
  inbound firewall can still connect with an outgoing socket. Both sides
  accept either direction; when both succeed, the connection opened by the
  smaller ID wins. Both sides send a `hello` with their public key; the
  receiver checks that the key fingerprints to the claimed device ID, then both
  sides send a signed `auth` frame that includes a fresh X25519 ephemeral
  public key. A stalled handshake is closed after 10 seconds.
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

### Network interface and Wi-Fi diagnostics

`NetworkInfoService` enumerates local interfaces through `dart:io` and exposes
interface names, IPv4/IPv6 addresses and broadcast hints. On Linux the native
method channel `io.amethystecos/network_info` also returns the real IPv4
netmask and broadcast address of each active interface via `getifaddrs`; other
targets keep the /24 broadcast hint. The same channel identifies the Wi-Fi
connection. The Devices tab and Settings show the current snapshot, the Wi-Fi
status and a clear error if reading the network fails. Discovery uses the same
service for directed broadcast targets and unicast probes.

How the Wi-Fi name is read on each platform:

- **Android:** `ConnectivityManager` reports the active transport (Wi-Fi,
  Ethernet, mobile data, VPN) and `WifiManager` reports the SSID and signal
  strength. Android needs location/nearby-Wi-Fi permission to show the SSID.
  The app asks for it only when you press **Allow** in Settings or Devices.
  Turning on location services is also required by Android to expose the SSID.
- **Windows:** the WLAN API returns the connected SSID, interface description
  and signal quality. `GetAdaptersAddresses` reports the active transport.
  Windows 11 may also need location access for Amethyst Ecos in Windows
  Settings; otherwise the app shows a permission hint instead of the name.
- **Linux:** NetworkManager is queried over the system D-Bus for the active
  Wi-Fi device, SSID and signal strength. When NetworkManager is not running,
  the app detects wireless interfaces through sysfs and tries `iwgetid` or
  `iw` to read the SSID. Wired connections still work without Wi-Fi details.

The Wi-Fi name is display-only. It is never stored in identity, database or
log files and is never sent to other devices. Device identity never depends on
the SSID, IP address, MAC address or hostname.

On platforms without native netmask data the /24 broadcast hint is only a
discovery helper. mDNS/DNS-SD and Android NSD remain future work; the current
transport works on all three targets through UDP/TCP sockets.

### Discovery fallback and Linux firewalls

On Linux and Windows, the app also sends periodic unicast beacons to the hosts
in its own IPv4 subnet (up to 1024 addresses; a larger subnet is reduced to
the local /24). A peer answers with a unicast reply, which a stateful firewall
accepts because it belongs to an outgoing flow. Pressing **Scan** sends the
probes immediately. This lets Linux discover and connect to peers even when
its firewall blocks unsolicited inbound broadcasts.

For devices to dial Linux inbound (and for compatibility with older builds),
open the app's service in the active firewalld zone:

```sh
sudo firewall-cmd --add-service=amethystecos --permanent
sudo firewall-cmd --reload
```

The RPM and DEB packages install `/usr/lib/firewalld/services/amethystecos.xml`
(UDP 45231, TCP 45232). Without firewalld, allow inbound UDP 45231 and TCP
45232 in your firewall. If a router blocks LAN traffic completely, use
**Devices → Connect by address** and enter the other device's `host:port` (the
listening port is shown in Settings). The handshake and authentication are
identical to beacon-driven connections.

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
- `message_type` (`text` or `file`; older databases contain only `text`)
- `message_content` (the text, or for a file message the display name)
- attachment metadata for file messages: random `fileId`, original display
  name, size in bytes, SHA-256 digest, optional MIME type and the sharing
  device ID. It is stored as JSON in the existing `body` column with
  `kind = file`, so schema version 1 stays readable by older builds and older
  text messages keep loading.
- `created_at` (UTC epoch milliseconds internally, formatted locally)
- `sender_sequence_number` (`seq`, starting at 1 per sender per ecosystem)
- `protocol_version`
- delivery/read status (`queued`, `sent`, `delivered`, `seen`, `seenAll`) with per-recipient `deliveredTo`, `readBy` and a `recipients` snapshot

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

## Ecosystem-wide file sharing

Files are first-class `file` messages inside the same Amethyst Table
conversation as text. A shared file appears with its original name, extension
and category icon, size, sender, and download/transfer state.

### Lifecycle

1. A member selects a file (Android share sheet, or dropping files on the
table window on Windows/Linux).
2. The app validates the file and copies it in chunks into application-managed
shared storage, hashing it with SHA-256 while streaming.
3. An attachment message is stored in SQLite and sent as a signed `msg` frame
to the other ecosystem members. Its metadata is also returned by `syncState`
catch-up, so offline members receive it on reconnect.
4. Members see the attachment card in the table and press **Download**.
5. The receiver asks a connected member of the same ecosystem for the file,
   shows progress, verifies the received size and SHA-256, then moves the
   verified file into shared storage and saves a copy in the system Downloads
   folder.
6. A member who has downloaded a file can serve it to other members, even
after the original sender disconnects.

### Transfer protocol

All file frames use the existing signed, encrypted peer session created by
`LanMesh`; no extra port or unauthenticated service is opened.

- `fileHave` announces which random file IDs this device can serve, grouped by
ecosystem. It is exchanged on connect, after sharing and after a download.
- `fileReq` asks one member for a file from a byte offset (used for resume).
  The receiving member must be an accepted member of that one ecosystem.
- `fileStart`, `fileReady`, `fileChunk`, `fileAck`, `fileEnd` stream the file.
  Chunks are at most 192 KiB of raw bytes (base64 in one signed frame, below the
  512 KiB frame limit). The sender keeps up to 4 chunks in flight and the
  receiver acknowledges the window with a cumulative `fileAck`, so throughput
  is no longer one round trip per chunk while a slow receiver still applies
  backpressure. The final end step runs off the shared frame chain so chat
  frames are not queued behind file finalisation. SHA-256 is updated
  incrementally while importing and receiving, and a size+mtime-validated
  `.meta` sidecar caches the digest so serving a file does not rehash it on
  every request.
- `fileCancel` stops a transfer and removes its temporary bytes; `fileError`
reports a clear failure to the other side; `fileDone` confirms storage.
- A disconnect keeps the verified partial bytes; pressing **Retry** asks the
provider to continue from that offset. A wrong final size or SHA-256 discards
the partial file and reports an integrity error.

### Opening shared files

Clicking a file entry in Amethyst Table opens it with the operating system's
default application on Android, Windows and Linux.

1. If the file is already on this device (saved earlier to Downloads, saved in
   the current session, or still in shared storage), it opens immediately.
2. Otherwise the download starts automatically into the system Downloads
   folder, shows progress, verifies size and SHA-256, and opens the finished
   file when the transfer completes.
3. Partial or failed downloads are never opened. A second click while a
   download is running joins the active transfer instead of starting another.
4. Executable or configuration-changing types (`.exe`, `.apk`, `.sh`, `.msi`,
   `.jar`, `.ps1` and similar) ask for confirmation before opening.
5. Missing files, unavailable source devices, unsupported types and missing
   default applications show a clear message.

Android uses a FileProvider URI for app-stored files and the MediaStore
content URI for Downloads; desktop uses `cmd /c start` on Windows and
`xdg-open` on Linux.

### Standard Downloads location

A central `DownloadLocationService` resolves one download location on every
platform:

- **Android:** the public Downloads collection. On Android 10+ the file is
  inserted through MediaStore with `IS_PENDING`, so a partial file stays hidden
  until it is complete. Android 9 and older write to the public Downloads
  folder. There is no silent fallback to an app-private directory.
- **Windows:** the current user's Downloads known folder from
  `path_provider`, with the profile Downloads folder as fallback.
- **Linux:** `~/Downloads` from the XDG user directories, with `HOME` fallback.

Filenames are sanitized and preserved with their extension. Existing files are
never overwritten: a number is added (`notes (1).txt`). Desktop writes stream
into a temporary `.part` file beside the target and rename it into place, so
an incomplete file never appears as a finished download. Download errors are
shown on the attachment card and as a notice.

### Storage layout

Under the application-support folder as the database
(`<app support>/amethystecos/`):

- `shared/<ecosystemId>/<fileId>`: complete shared files served to members.
  Paths use only validated random IDs; user filenames never form a path, so
  `../` and absolute names cannot escape storage.
- `transfers/<ecosystemId>__<fileId>.part`: temporary incoming bytes, kept
  apart from shared files and removed after completion or cancellation.
- `downloads/<ecosystemId>/<name>` (legacy): copies saved by earlier releases.
  These files are left in place and never deleted automatically. Downloaded
  files from now on go to the system Downloads folder; deleting or leaving an
  ecosystem removes only its shared files and partial transfers, never user
  files in Downloads.

Files are capped at 1 GiB. Filenames are sanitized for display and downloads.

### Availability and ecosystem isolation

Every attachment belongs to one ecosystem. A download looks up metadata only
inside the requested ecosystem, rejects a file reference from another table,
and asks only connected members of that ecosystem. A file is reported as
available only when a connected member really holds it; if no reachable member
has it, the card shows a clear message and a **Retry** action. Downloaded
files are replicated locally and announced, so they stay available through
other online members while the sender is offline. A member who never
downloaded a file cannot serve it, and there is no cloud copy.

## Amethyst Table input and focus behaviour

On Windows, Linux and macOS, pressing **Enter** sends the message and keeps
keyboard focus in the composer, so the next message can be typed immediately.
**Shift + Enter** inserts a newline and does not send. Empty or
whitespace-only messages are rejected. On Android the soft keyboard sends with
its send action and the field is refocused afterwards. Switching ecosystems or
leaving the table disposes the input state cleanly.


## Local storage

SQLite is the database on Linux, Windows, macOS and Android, opened from the
application-support directory (`<app support>/amethystecos/amethystecos.db`).
It is never stored in the Git repository or source folders. The Chrome preview
uses an in-memory implementation because browsers cannot open the SQLite FFI
library; it does not persist across page reloads.

Schema version 3 contains:

- `settings` — local preferences as JSON values.
- `ecosystems` — id, name, creator, creation time, revision.
- `ecosystem_members` — per-ecosystem member rows with a composite key.
- `invitations` — all invitation states and membership snapshots.
- `messages` — message rows with indexes on `(ecosystem_id, created_at,
  message_id)` and `(ecosystem_id, sender_id, seq)`, plus delivery/read
  receipt columns `delivered_to`, `read_by` and `recipients` added in
  schema version 2, and `origin_sig` added in schema version 3. Older
  databases are upgraded in place with `ALTER TABLE`; no data is dropped.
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

Shared files use separate application-managed folders (`shared/`,
`transfers/`, `downloads/`) beside the database; see **Ecosystem-wide file
sharing** above.

## Security and privacy

- Persistent Ed25519 identity; private seed in platform secure storage.
- Signed handshake proves the peer owns the advertised public key and device ID.
- The session is encrypted with X25519 + HKDF-SHA256 + AES-256-GCM using fresh
  ephemeral keys for every connection.
- Every post-handshake frame is signed, timestamp-checked and nonce-checked.
- Invitations require explicit acceptance; prior trust never grants membership
  in another ecosystem. An `inviteAccept` frame is honoured only when the
  receiving creator has a matching pending invitation for that device.
- Relayed messages and receipts carry the author's Ed25519 signature over
  canonical fields; the relay's `senderKey` must fingerprint to the claimed
  device ID. A relay cannot forge a message or a receipt as another member.
- Line readers enforce the frame byte limit while buffering, discovery beacons
  are schema-validated, and known-device writes are throttled.
- At-rest data is not encrypted by the app (SEC-003): the SQLite database
  (message bodies, names, file metadata, invitations) and shared file bytes
  rely on operating-system user-file permissions. The identity seed is kept in
  OS secure storage (or the Linux AES-256-GCM fallback). Full-database
  encryption is not implemented; use OS full-disk encryption when at-rest
  confidentiality from other processes or an offline attacker is required.
- Membership, invitation and message frames are authorized against local
  ecosystem membership at the controller/service layer, not only in the UI.
- Message protocol version and per-sender sequence numbers are validated.
- Input lengths are bounded by the frame size limit and message trimming.
- Listeners bind to all IPv4 interfaces on the ephemeral TCP port while the
  app process runs. On desktop the process keeps running after its window is
  closed; on Android the optional foreground service keeps it eligible for
  network work while the user enabled background mode.
- File requests and chunks require membership of that one ecosystem. File paths
  use validated random IDs only (no traversal). Received files are checked
  against their expected size and SHA-256 before being kept, and file frames
  have bounded chunk and frame sizes. Android shared content URIs are copied
  into app cache with a temporary grant and the cache copy is removed after
  sharing or cancelling.
- No Wi-Fi passwords are requested or stored.
- No analytics, telemetry, ads or external network calls are made by the core.
- The app treats "local network available" separately from "internet
  available"; it never checks for internet access to function.
- Private keys, chat bodies and identities are never sent to any external
  service.

## Supported platforms

| Platform | Status (Version 1.0.0) |
| --- | --- |
| Linux desktop (Fedora 45 XFCE) | Built, packaged as RPM and DEB, and launched as an ordinary user. Identity creation, keyring storage, encrypted fallback with no keyring, restart persistence and existing-identity protection were verified on Fedora. Other distributions use the same standard interfaces but were not run here. |
| Windows desktop | Source, runner and native OLE file-drop channel are present. The release executable builds on Windows 11 with Visual Studio Build Tools 2022 (2026-12-23 pass). Real LAN runtime and a packaged ZIP were not exercised in this pass. |
| Android | Release APK requires `android/key.properties` and a release keystore; the build fails instead of falling back to the debug key. Not installed on a physical phone in this environment. |
| Chrome/web | UI preview only. Socket and SQLite/secure-storage native paths are not usable as a full local-network app in a browser. |

### Platform notes

**Android**

- Runtime permission: the app asks for location/nearby-Wi-Fi access only when
  the user presses **Allow** in Settings or Devices, to display the current
  Wi-Fi name. Without it, discovery and chat still work and the SSID is hidden.
- Native share sheet: `MainActivity` declares `ACTION_SEND` and
  `ACTION_SEND_MULTIPLE` for `*/*`. With `launchMode="singleTask"`, a share
  while Amethyst Ecos is running goes to the existing activity through
  `onNewIntent` instead of opening a second instance; a cold start still
  receives the file. Both warm and cold-start content URIs are copied into
  app cache on a worker thread, off the UI thread, then the app shows the existing ecosystem-selection sheet and posts
  the file in that table. Already-processed intents are consumed once.
- The app does not use multicast sockets, so it does not declare
  `CHANGE_WIFI_MULTICAST_STATE` or acquire a `MulticastLock`.
- Local network discovery uses broadcast sockets. The engine keeps running
  while the process is alive, including while the activity is in the
  background. Android can still suspend or stop the process for battery
  reasons unless background mode is enabled.
- Background mode starts an optional `connectedDevice` foreground service
  (`BackgroundService`) with a low-importance ongoing notification. It is
  started only when the user enables background mode and is stopped when the
  user turns it off. There is no boot-time automatic startup.
- A force-stop always stops the app and its service. After a force-stop, the
  app receives events again only after the user opens it.
- Notification channels are created per category. Android 13+ asks for
  `POST_NOTIFICATIONS` when notifications are enabled and when background
  mode is enabled. If denied, in-app toasts still work, native notifications
  are skipped, and Settings shows **Blocked by system**.

**Linux**

- Downloads are saved in `~/Downloads` (XDG user directory) through
  `path_provider`.
- Native notifications call `org.freedesktop.Notifications` over the session
  D-Bus from a worker thread, not the GTK main loop, so a slow daemon does not
  freeze the UI. The `default` action presents the window and forwards
  the route to Dart. If no notification daemon is available, the show call
  returns false and the app keeps working; `notify-send` is used only when the
  native channel is missing.
- Closing the window hides it to the system tray. The process, network engine
  and listeners keep running. The tray menu offers **Open Amethyst Ecos**, the
  current connection status and **Exit Amethyst Ecos**.
- The tray uses `GtkStatusIcon` (XEmbed), which works with the Xfce status tray
  plugin and other desktops that support legacy tray icons. If the desktop has
  no tray support, the tray icon cannot be shown; the app still keeps running
  in the background, and relaunching the executable shows the window again.
- The GTK application uses a unique application ID (single instance). A second
  launch forwards activation to the running process and presents its hidden
  or minimised window instead of starting another database/network owner.
- **Exit** calls Dart `onExitRequested` to flush pending saves. Dart answers
  with `BackgroundService.quit()`, which quits at once; a 6-second native
  fallback still ends a hung engine, longer than Dart's 3-second flush budget.
- Enabling automatic startup writes `~/.config/autostart/amethystecos.desktop`
  with `--background`. Disabling removes it. Automatic startup is independent
  of the hide-on-close behaviour.
- Secure storage uses the libsecret C API through the app's native channel.
  It works with any Freedesktop Secret Service provider (`org.freedesktop.secrets`),
  for example GNOME Keyring, `oo7-daemon`, or KWallet/KSecretService on KDE.
  The app tries D-Bus activation and then starts an installed provider through
  its standard systemd user unit, so it does not depend on one distribution or
  desktop.
- If no provider is usable, or the keyring is locked and cannot be read, the
  app uses an encrypted local fallback next to `identity.json`
  (`device_secrets.dat` and `device_secrets.key`, mode 0600). The seed is
  encrypted with AES-256-GCM and never stored in plain text. The app opens
  normally and moves the seed into the keyring when one becomes available.
- An existing keyring-backed identity is never replaced when the keyring is
  temporarily unavailable; the app shows the reason and **Try again**.
- The XDG desktop portal (`org.freedesktop.portal.Desktop`) warnings printed
  by GTK on minimal XFCE sessions are optional desktop-integration messages.
  They do not affect Amethyst Ecos and are unrelated to secure storage.
- Wi-Fi state and SSID are read from NetworkManager over D-Bus, with sysfs +
  `iwgetid`/`iw` as a fallback when NetworkManager is not running.
- Discovery sends broadcast and directed broadcast. Firewalls that block UDP
  45231 prevent automatic discovery; use manual connect.
- mDNS integration is not implemented.

**Windows**

- Secure storage uses the plugin's Windows credential adapter.
- Wi-Fi state and SSID are read through the native WLAN API. If Windows
  location access is off, the app shows the Wi-Fi connection state and a hint
  to enable location access for the name.
- Windows Defender Firewall may prompt for the app's TCP listener and UDP
  broadcast the first time it runs. Allow private networks only.
- Downloads are saved in the current user's Downloads known folder through
  `path_provider`. Dropped files are copied with async streaming; SHA-256 runs
  in a short-lived isolate so large transfers do not block the UI. Application
  shutdown waits at most a few seconds for pending saves before closing the
  database.
- Native notifications use a tray balloon through `Shell_NotifyIcon` in the
  runner. The tray icon is present for the whole process lifetime; its menu
  offers **Open Amethyst Ecos**, connection status and **Exit Amethyst Ecos**.
  Clicking the icon, the balloon or the Open item reopens the hidden window;
  a balloon click also forwards the notification route to Dart. Windows does
  not expose Focus Assist or per-app permission to a plain Win32 process, so
  `getStatus` reports unknown and Settings shows **Not verified**.
- **Exit** asks Dart to flush state (`onExitRequested`); Dart answers through
  `BackgroundService.quit()`, and a 6-second native fallback still ends a
  hung engine.
- Closing the window hides it to the tray. The process, engine and network
  listeners keep running until **Exit Amethyst Ecos** is chosen from the tray.
- Enabling automatic startup writes the current-user Registry value
  `Amethyst Ecos` under `Software\Microsoft\Windows\CurrentVersion\Run`
  with the `--background` argument. Disabling removes the value. The app
  starts hidden in the tray when launched by automatic startup.
- Native build requires Visual Studio with the Desktop C++ workload; it cannot
  be produced from Linux. The Windows runner changes in this update were not
  compiled or run in the Linux environment used here; see TESTING_REPORT.md.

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
│  ├─ files/
│  │  ├─ file_transfer_service.dart  shared/transfer storage, streaming, SHA-256
│  │  ├─ download_location_service.dart  system Downloads resolver, safe unique writes
│  │  ├─ file_open_service.dart  open files with the platform default app
│  │  └─ incoming_share.dart    Android share-sheet bridge
│  ├─ notifications/
│  │  ├─ notification_engine.dart   central pipeline: filtering, dedupe, retry
│  │  ├─ background_service.dart    tray, autostart and exit platform bridge
│  │  └─ notification_service.dart  native notification + route bridge
│  ├─ identity/
│  │  ├─ local_identity.dart    identity load/create, metadata, rename
│  │  └─ secret_store.dart      platform secure store + test store
│  ├─ models/                   ChatMessage, FileAttachment, Ecosystem, member, Invitation, device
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
│  ├─ background/              first-launch background preference
│  ├─ splash/                   splash art and gate
│  ├─ shell/                    responsive navigation
│  ├─ ecosystems/               list, create sheet, detail, Amethyst Table
│  ├─ devices/                  radar, list, filters, invite/manual connect
│  ├─ invitations/              accept/decline/cancel
│  └─ settings/                 preferences, identity, rename, network info
└─ shared/widgets/              glass panel, buttons, shard, chips, layout, file drop region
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
- Linux: `clang`, `cmake`, `ninja`, GTK 3 development headers and libsecret
  development headers (`libsecret-devel`). Optional packaging tools:
  `rpm-build` for the RPM and `dpkg-deb` for the DEB.
- Windows: Visual Studio with Desktop C++ workload.
- Android: Android SDK with platform 36, build-tools 36.0.0, NDK 28.2,
  CMake 3.22.1 and JDK 17 or newer; a device or emulator. Min SDK 24.

| Dependency | Purpose | License / status |
| --- | --- | --- |
| `material_ui` | Material widgets for Flutter 3.50 | BSD, maintained |
| `cryptography` | Ed25519 keys, signing, verification, SHA-256 | Apache-2.0 |
| `path_provider` | OS application-support directory | BSD |
| `sqlite3` | SQLite FFI access with native asset build | MIT |
| `flutter_secure_storage` | OS secure key storage on Android/Windows/Linux/macOS | BSD-3-Clause |
| `androidx.core:core` (Android only) | `FileProvider` for opening stored shared files | Apache-2.0 |

No cloud, auth or analytics packages are present. Notifications, Downloads and
file opening use the existing platform channels; no notification or file
picker package was added.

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

Release builds require a real signing key. Create `android/key.properties`
(git-ignored) and point it at a git-ignored keystore; `flutter build apk
--release` and `tool/release.sh android` fail when it is missing:

```properties
storeFile=/absolute/path/to/upload-keystore.jks
storePassword=***
keyAlias=upload
keyPassword=***
```

### Linux packages (RPM and DEB)

The packaging scripts use the native tools (`rpmbuild` and `dpkg-deb`). They
do not need root, `fakeroot` or `nfpm`.

```bash
flutter build linux --release
tool/package_linux.sh            # RPM and DEB
```

Artifacts in `dist/1.0.0/linux/`:

- `AmethystEcos-1.0.0-1.fc45.x86_64.rpm`
- `AmethystEcos-1.0.0-amd64.deb`

Both install the Flutter bundle under `/opt/amethystecos/`, add the launcher
`/usr/bin/amethystecos` (symlink), the desktop entry
`/usr/share/applications/amethystecos.desktop` and the icon under
`/usr/share/icons/hicolor/512x512/apps/`. The RPM declares `gtk3`, `libsecret`,
`glib2` and recommends `NetworkManager`, `oo7-daemon` and `gnome-keyring`.
The DEB declares `libgtk-3-0`, `libsecret-1-0`, `libglib2.0-0`, `libc6` and
`libstdc++6`, and recommends `network-manager` and `gnome-keyring`.
A keyring package is optional: the app works with the encrypted local fallback
when no Secret Service provider is installed.
Removing a package never removes user databases, fallback key files or keyring
items in `~/.local/share/` and `~/.local/share/keyrings/`.

`packaging/linux/nfpm.yaml` is kept as an alternative for hosts with `nfpm`:

```bash
nfpm package -f packaging/linux/nfpm.yaml -p deb
nfpm package -f packaging/linux/nfpm.yaml -p rpm
```

### Windows package

On a Windows host with Visual Studio and Flutter:

```powershell
./tool/package_windows.ps1
```

This writes `dist/1.0.0/windows/AmethystEcos-1.0.0-win-x64.zip` (full bundle:
exe, DLLs, Flutter data and plugins) and a copy of the executable named
`AmethystEcos-1.0.0-win-x64.exe`. The EXE must stay with the DLLs and `data/`
folder from the ZIP. `.github/workflows/release.yml` has a `windows-latest`
job that runs the same script and uploads the ZIP.

### All release artifacts

```bash
tool/release.sh                  # Linux packages + Android APK + SHA256SUMS
tool/release.sh linux            # Linux only
tool/release.sh android          # Android only
```

The script writes `dist/1.0.0/SHA256SUMS` with one SHA-256 line per artifact.
`.github/workflows/release.yml` runs the same builds on Fedora, Ubuntu,
Android and Windows runners when a `v*` tag is pushed or the workflow is
started manually. The workflow file is provided for CI; the Fedora, Android
and Windows jobs were not executed in this local environment (no CI access,
no Windows host).

### Android signing

`android/app/build.gradle.kts` signs release builds with `android/key.properties`
when that file exists. Otherwise it falls back to the debug keystore, which
produces a locally test-signed APK suitable for sideloading and testing, not
for Play Store distribution. Keep the keystore and `key.properties` out of Git
(they are ignored).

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
- Wi-Fi report parsing for connected, permission-denied, wired, malformed and
  unavailable states, native channel error handling and endpoint parsing.
- Manual connection from the larger device ID, rejection of forged invitation
  acceptance and non-creator membership changes, member rename propagation and
  last-opened-ecosystem restore.
- Widget layout on desktop and 360 px phone sizes, create-ecosystem flow and
  every destination.
- Message receipt model round-trip, schema version 2 receipt persistence and
  read-receipt resend data, safe unique Downloads writes without overwriting,
  and dangerous file-type detection.
- File metadata validation, safe filenames, streamed sharing, resume after a
  partial receive, SHA-256 rejection, download collision handling and Android
  share-list parsing.
- Loopback file sharing: attachment delivery, real byte transfer in multiple
  chunks, local download and file persistence after restart, non-member
  rejection, traversal rejection, ecosystem isolation, and serving a downloaded
  file after the original owner disconnects.
- Composer focus behaviour: repeated Enter sends without losing focus,
  Shift+Enter inserts a newline, empty messages are rejected, and Android's
  send action refocuses the field.
- Attachment card rendering in the Amethyst Table widget.
- Notification engine: master switch, category filters, unique-event
  deduplication, presence cooldown, OS permission denial and bounded delivery
  retries.
- Background preference: onboarding choice persists after a restart, existing
  users are asked once, and notification settings and categories persist.
- Loopback notification coverage: invitation, accepted-invitation, message and
  background message notifications; sender is not notified of its own
  message; a hidden/background app still notifies and keeps the message
  unread; messages still arrive with notifications turned off.

There is no physical two-device test in this repository environment; see
Limitations and TESTING_REPORT.md.

## Permissions

**Android manifest:** `INTERNET` for the UDP broadcast discovery socket and TCP
listener; `ACCESS_NETWORK_STATE` and `ACCESS_WIFI_STATE` for the active
transport; and `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` and
`NEARBY_WIFI_DEVICES` to show the current Wi-Fi name. The location/nearby-Wi-Fi
permission is a runtime permission asked only when the user presses **Allow**;
the app works without it and simply hides the SSID. `POST_NOTIFICATIONS` is
requested when **Notifications** is turned on in Settings and when background
mode is enabled. `FOREGROUND_SERVICE` and
`FOREGROUND_SERVICE_CONNECTED_DEVICE` allow the optional connected-device
background service; `CHANGE_NETWORK_STATE` and `CHANGE_WIFI_STATE` are normal
privacy permissions required for a `connectedDevice` foreground service.
`WRITE_EXTERNAL_STORAGE` is declared with `maxSdkVersion="28"` for the public
Downloads folder on Android 9 and older; Android 10+ uses MediaStore without
a storage permission. The activity uses `launchMode="singleTask"` and a
FileProvider (`<applicationId>.fileprovider`) for opening stored files.

**Desktop startup and notifications:** automatic startup is per-user and
removable: `~/.config/autostart/amethystecos.desktop` on Linux and the
`HKCU\Software\Microsoft\Windows\CurrentVersion\Run` value `Amethyst Ecos`
on Windows. Linux notifications need a session D-Bus notification daemon;
the desktop tray needs a system tray (for example the Xfce status tray
plugin). Windows notifications depend on the system notification settings
for the app. Turning both switches off removes the startup entry and stops
capturing notifications; it does not change local ecosystem behaviour.

**Firewall:** allow private-network inbound TCP for the app's listener
(45232 when available) and UDP 45231 if automatic discovery is needed. On
Linux with firewalld, add the installed `amethystecos` service to the active
zone.

## Current implementation status (Version 1.0.0)

Verified in this environment (Fedora 45 XFCE and Windows 11, Flutter 3.50.3):

- `flutter analyze` reports no issues. `flutter test` passes the full suite,
  including secure-storage, encrypted fallback, identity-preservation, sync,
  file-sharing and chat-input focus tests.
- Linux release bundle builds with `flutter build linux --release` and launches
  as an ordinary user.
- Linux identity is created once, the seed is stored in the Secret Service
  keyring when available, and the same device ID is restored after restart.
- On an isolated bus with no Secret Service provider, the app starts normally
  and creates an encrypted fallback seed with mode 0600; no plaintext seed is
  present. Restart restores the same device ID.
- When an existing identity cannot be read because storage is temporarily
  unavailable, no replacement identity is generated.
- RPM and DEB packages build, contain the bundle, launcher, desktop entry and
  icon, and declare runtime dependencies. The RPM was extracted and its
  executable was launched as a user; a system-wide `dnf install` was not run
  here.
- The Android release APK builds (local debug-signed unless a release key is
  provided). It was not installed on a physical phone in this environment.
- Linux close-to-background was smoke-tested on the Fedora 45 XFCE session:
  sending the window close request hid the window and the process stayed
  alive with the network engine running.
- Notification engine, background preference persistence, category settings
  and loopback message/invitation notifications pass automated tests. Native
  tray/notification interaction on Linux, Android runtime service behaviour
  and the Windows runner were not interactively tested here; see
  TESTING_REPORT.md for the exact verification per platform.

Fully implemented in code and covered by automated tests:

- Persistent Ed25519 identity with device ID as public-key fingerprint.
- OS secure storage for the private seed (native libsecret channel on Linux,
  flutter_secure_storage on Android/Windows), with legacy file migration,
  locked/unavailable keyring errors and startup retry.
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
- Android release APK build (`flutter build apk --release`, signed with the
  configured release key; no debug fallback) and web compile check.
- Ecosystem-wide file sharing in Amethyst Table: streamed import with SHA-256,
  attachment messages, download progress, retry/resume, cancel, integrity
  verification, ecosystem isolation and member-to-member availability.
- Android native share-sheet receiver and ecosystem-selection sheet in code.
- Windows (OLE `IDropTarget`) and Linux (GTK drag-dest) native file drop
  channels with a visual drop overlay and multi-file support in code.

Implemented in code but not fully verified in this environment:

- Windows runtime: LAN discovery/invite/chat, packaged ZIP and native
  drag-and-drop were not exercised; only the release build was checked on
  Windows 11 with Visual Studio Build Tools 2022.
- Android runtime: install, permissions, backgrounding, lifecycle and
  safe-area behavior on a physical device.
- Debian/Ubuntu package installation and runtime (the DEB is built on Fedora
  and checked structurally; installing it on Debian/Ubuntu is not verified).
- Real two-device LAN discovery/invite/chat flow across two physical devices
  (covered by loopback integration tests only).

Implemented in code and covered by automated tests in this update:

- Brand tagline on splash, onboarding, application information and empty
  states.
- Standard Downloads location service with safe temp-file finalization and
  collision-safe names.
- Open shared files directly from Amethyst Table with download-then-open,
  dangerous-type confirmation and Android FileProvider support.
- Device removal with confirmation, persisted block list and ecosystem
  membership revocation.
- Per-recipient delivery and read receipts with schema version 2 migration and
  reconnect resend.
- Central notification engine with category filters, unique-event
  deduplication, presence cooldowns, permission status and bounded delivery
  retries; in-app Amethyst toast plus native Android channels, Windows tray
  balloon and Linux `org.freedesktop.Notifications` D-Bus calls.
- Notification coverage for messages, invitations (new/accepted/declined/
  cancelled/expired), device presence, file shares/transfers, and ecosystem
  membership changes.
- First-launch background preference in onboarding (and one-time prompt for
  existing users), persisted and editable in Settings.
- Desktop hide-to-tray close interception, tray menu with Open/status/Exit,
  and explicit full exit; Linux XDG and Windows Registry automatic startup
  separate from manual background operation.
- Android optional `connectedDevice` foreground service behind background mode,
  with runtime permission status detection.
- Continuous water-like Amethyst backdrop animation and right-edge chat
  scrollbar.

Not implemented or not verifiable in this environment:

- mDNS/DNS-SD advertising or Android NSD discovery.
- QR-code connection assistance.
- Background execution after an Android force-stop or strict battery
  restriction, and automatic startup on Android at boot. Native notifications
  still require the app process to be running on all three platforms.
- Notification route opening on Windows (Linux forwards the route through the
  D-Bus default action; Android routes work through a PendingIntent).
- Image previews, in-chat media playback and typing indicators.
- A desktop file-picker button (desktop sharing uses drag-and-drop; Android
  uses the native share sheet).
- Physical-device hardware testing and Windows runtime/build verification in
  this Linux pass.

## Known limitations and remaining platform checks

- **Build coverage:** in this update `dart format`, `flutter analyze`, the
  full test suite, `flutter build linux --release`, `flutter build apk
  --release` and the Linux RPM/DEB packaging were run on Fedora 45. The
  Windows runner gained the tray icon, close-to-background handling, balloon
  notifications and Registry autostart source, but Windows was not built in
  this Linux environment, so `flutter build windows --release` and Windows
  runtime checks remain open. Physical two-device LAN runtime checks and an
  Android device run remain open. See TESTING_REPORT.md.
- **Web is a preview:** browsers cannot bind UDP/TCP sockets or open the SQLite
  native asset used here, so the web build uses an in-memory store and cannot
  persist, discover or sync. Web is retained only as a UI preview.
- **Discovery scope:** IPv4 broadcast on one LAN. Routers with client isolation,
  broadcast filtering or separate subnets/VLANs will not discover each other.
  There is no mDNS, relay or internet fallback.
- **Android backgrounding:** the network engine keeps running while the
  process is alive, but Android can suspend or stop background apps to save
  battery. Background mode starts an optional connected-device foreground
  service with an ongoing notification; a force-stop always stops it. Android
  has no boot-time automatic startup in this app.
- **Offline delivery:** no always-online relay. A disconnected member gets
  missed messages after reconnecting to a member that retained them.
- **Wi-Fi name is diagnostic only:** the SSID is read from the OS, shown
  locally, never stored and never sent to peers or used as identity.
- **Linux secure storage:** the app prefers the desktop Secret Service keyring
  and automatically tries D-Bus activation and standard systemd user units.
  Without a keyring it uses an encrypted local fallback (AES-256-GCM, mode
  0600 files) and still starts. The fallback key file is readable by the same
  user account, so a desktop keyring gives stronger at-rest protection. Other
  Linux distributions use the same standard interfaces but were not physically
  tested in this pass; only Fedora 45 XFCE was run here. The plugin is not used
  on Linux because its native error path could terminate the process; the app
  uses its own libsecret channel instead.
- **Linux drag-and-drop build:** `linux/runner/file_drop_channel.cc` uses the
  existing GTK 3 and Flutter Linux embedding APIs and was written for this
  pass, but it could not be compiled or run on the Windows development host.
- **Linux firewall:** outbound unicast probes and outbound TCP connections let
  Linux discover and connect through a default firewalld public zone. Inbound
  connections from other devices need the `amethystecos` firewalld service (or
  UDP 45231 and TCP 45232) allowed; without that, older peers that wait for the
  smaller ID to dial inbound cannot reach Linux.
- **Windows firewall:** inbound listener may need a private-network firewall
  allowance on first run.
- **Wi-Fi name permissions:** Android requires location/nearby-Wi-Fi
  permission and location services to expose the SSID; Windows 11 may require
  location access. Linux needs NetworkManager (or `iwgetid`/`iw`) for the
  SSID. Without these the app shows Wi-Fi connection state where available,
  a clear hint, and the Allow button on Android. Subnet masks are still not
  displayed.
- **File availability:** there is no cloud copy and no automatic background
  pre-download. A file can be downloaded only while a connected ecosystem
  member holds it. A member who downloaded it can serve it after the original
  sender leaves. Shared files are capped at 1 GiB; downloads go to the system
  Downloads folder. Legacy app-folder downloads are left untouched and can
  still be opened through the local shared copy.
- **Notifications:** local only. They require the app process to be running;
  there is no push service or cloud messaging. Linux needs a
  `org.freedesktop.Notifications` daemon and a system tray for the tray icon;
  Windows uses a tray balloon; Android requires `POST_NOTIFICATIONS` on
  Android 13+ and per-category channels. If the OS blocks notifications, the
  app and in-app banners keep working and Settings shows the block.
- **Desktop drag-and-drop:** implemented through native channels on Windows
  (`IDropTarget`) and Linux (GTK `text/uri-list`). The Windows build is compiled
  here; neither native drop path was exercised with a real file-manager drag
  in this environment, and Windows/Linux runtime drag behavior remains to be
  verified on a desktop.
- **Android share sheet:** manifest filters and content-URI copying are in
  place; runtime sharing from another app was not tested on a physical device
  or emulator in this environment.
- **Roles:** creator/member only; no transfer of ownership or admin promotion.
- **Testing gaps:** no emulator/device tests, no OS-level firewall tests, no
  physical two-device run, no network interruption test outside loopback.

## Release 1.0.0 artifacts

After `tool/release.sh` (and `tool/package_windows.ps1` on Windows):

| Target | Path |
| --- | --- |
| Fedora RPM | `dist/1.0.0/linux/AmethystEcos-1.0.0-1.fc45.x86_64.rpm` |
| Debian/Ubuntu DEB | `dist/1.0.0/linux/AmethystEcos-1.0.0-amd64.deb` |
| Android APK | `dist/1.0.0/android/AmethystEcos-1.0.0-android.apk` |
| Windows bundle | `dist/1.0.0/windows/AmethystEcos-1.0.0-win-x64.zip` |
| Windows executable | `dist/1.0.0/windows/AmethystEcos-1.0.0-win-x64.exe` |
| Checksums | `dist/1.0.0/SHA256SUMS` |

Windows artifacts are produced on a Windows host or by the CI workflow.

## Installation

Fedora / RPM:

```bash
sudo dnf install ./AmethystEcos-1.0.0-1.fc45.x86_64.rpm
amethystecos
```

Debian / Ubuntu:

```bash
sudo apt install ./AmethystEcos-1.0.0-amd64.deb
amethystecos
```

Android: copy `AmethystEcos-1.0.0-android.apk` to the phone and allow
installation from unknown sources, or run `adb install AmethystEcos-1.0.0-android.apk`.

Windows: extract `AmethystEcos-1.0.0-win-x64.zip` and run
`AmethystEcos-1.0.0-win-x64.exe` from that folder.

## Troubleshooting

- **A new Linux install shows no keyring error:** the app uses the encrypted
  local fallback when no Secret Service provider is running. It moves the seed
  into the keyring automatically when a provider becomes available.
- **"Existing device identity could not be read" on Linux:** an older identity
  is stored in a keyring that is locked or not running. Unlock the login
  keyring or start a provider, then click **Try again**. Common providers are
  `gnome-keyring` (GNOME, Cinnamon, MATE) and `oo7-daemon` (Fedora/RHEL). On
  KDE, unlock KWallet. The app never creates a replacement identity in this
  case.
- **"Keyring is locked":** unlock the login keyring in your desktop session
  and retry.
- **Devices do not discover each other:** check that both are on the same
  subnet, that the router does not isolate clients or block UDP 45231, and
  allow inbound TCP in the firewall. Use **Devices → Connect by address** with
  the listening port shown in **Settings** as a fallback.
- **GTK prints `Failed to read XDG desktop portal settings` on XFCE:** this is
  an optional desktop-portal warning from GTK. It is not caused by
  Amethyst Ecos and does not affect the app or its secure storage.
- **A shared file cannot be downloaded:** the sender and receiver must be
  connected in the same ecosystem, and at least one connected member must hold
  the file. Wait for a member with the file to come online, then press
  **Retry**; a partial download resumes from its last confirmed byte.
- **A download says the integrity check failed:** the received data did not
  match the attachment's SHA-256. The partial file was removed; press **Retry**
  against another connected member that has the file.
- **Amethyst Ecos does not appear in Android's share menu:** share the file from
  an app or file manager that uses Android's standard **Share** action; the app
  registers `ACTION_SEND` and `ACTION_SEND_MULTIPLE` for all types.
- **Dropping a file on the Amethyst Table does nothing:** drag a real file from
  Explorer or a Linux file manager over the open table conversation. The drop
  overlay appears while hovering; folders are ignored and only files are
  accepted.

## Roadmap

- [x] Persistent identity and secure seed storage
- [x] SQLite persistence with migrations and legacy import
- [x] UDP discovery, signed framing and authenticated loopback flow
- [x] Invite-only ecosystems with independent Amethyst Table chat
- [x] Per-sender sequence sync and offline catch-up
- [x] Manual connect fallback and network diagnostics
- [ ] mDNS/DNS-SD and Android NSD discovery adapters
- [x] Native Wi-Fi state and SSID on Linux, Windows and Android
- [ ] Native subnet masks and adapter-type details
- [x] Persist last selected ecosystem (local read positions still in memory)
- [ ] Persist per-ecosystem read positions
- [x] Foreground/background execution strategy for Android (optional foreground service)
- [x] File sharing inside an ecosystem (Android share sheet, Windows/Linux drag-and-drop)
- [x] Android release APK build
- [x] Standard system Downloads folder on Android, Windows and Linux
- [x] Native notifications on Android, Windows and Linux (local, app running)
- [x] Central notification engine with categories, deduplication and permission status
- [x] First-launch background preference and Settings controls
- [x] Desktop hide-to-tray, tray menu and explicit Exit
- [x] XDG/Registry automatic startup separate from manual background operation
- [x] Product tagline across splash, onboarding, About and empty states
- [x] Open shared files directly from Amethyst Table
- [x] Device removal with persisted trust revocation
- [x] Delivery and per-recipient read receipts
- [x] Continuous water-like Amethyst Table backdrop and right-edge scrollbar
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
