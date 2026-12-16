# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

This repository is a **Flutter/Dart client for [Daccord](https://github.com/DaccordProject)** — a free, open-source chat platform for communities. It is a **fork of [Bonfire](https://github.com/OpenBonfire/bonfire)**, a fast cross-platform Discord client written in Flutter.

We are repurposing Bonfire's mature, well-structured Flutter UI and reusing as much of it as possible, while **replacing its Discord networking layer with the Accord protocol**. The goal is a native, multi-platform Daccord client that reaches feature parity with the existing Godot-based [`daccord`](https://github.com/DaccordProject/daccord) client.

### Hard requirements (do not violate)

- **No Discord integration.** This client talks **only** to Daccord/Accord servers. All `discord.com`, `cdn.discordapp.com`, Discord gateway, Discord OAuth/token, and Firebase-push code paths are to be removed or replaced. Do not add Discord endpoints back.
- **License stays GPLv3.** Bonfire is licensed GPL-3.0 and we retain it. See `LICENSE`. AccordKit-Dart and the Godot daccord client are MIT — GPLv3 may incorporate MIT-licensed code, so depending on `accordkit` is fine. Keep the `LICENSE` file as GPL-3.0; any new files inherit GPLv3.
- **Reuse Bonfire.** Prefer adapting existing Bonfire widgets, controllers, routing, theming, and caching over rewriting. The networking/models swap is the bulk of the work; the UI should change as little as possible.
- **Voice, video & screen sharing are implemented.** Real-time voice, video, and screen sharing (LiveKit/WebRTC transport) are fully supported. Maintain and extend the existing voice stack; don't stub or hide voice UI.

## The three repositories involved

| Repo | What it is | Language | License | Role here |
|------|-----------|----------|---------|-----------|
| **this repo** (was `bonfire`) | Flutter UI we're adapting | Dart/Flutter | GPL-3.0 | The client we ship |
| [`daccord`](https://github.com/DaccordProject/daccord) (`../daccord`) | Existing reference client | GDScript / Godot 4.5 | MIT | Feature/UX reference to match |
| [`accordkit-dart`](https://github.com/DaccordProject/accordkit-dart) (`../accordkit-dart`) | Accord protocol SDK | Dart | MIT | Our networking layer (replaces firebridge) |

The Accord server backend is [`accordserver`](https://github.com/DaccordProject/accordserver) (Rust). The protocol is documented via [`accordserver-mcp`](https://github.com/DaccordProject/accordserver-mcp).

## Architecture (inherited from Bonfire)

- **State management:** Riverpod 3 (`flutter_riverpod`, `riverpod_annotation` with codegen → `*.g.dart`).
- **Models / serialization:** primarily provided by `accordkit` (`Accord*` types). The handful of client-local models (server config, session, device profile, space folders, settings) hand-roll `fromJson`/`toJson` — they're small and Hive-backed, so codegen serializers aren't used. The only generated files in `lib/` are Riverpod's `*.g.dart` files.
- **Routing:** `go_router`.
- **Local storage:** `hive_ce` — boxes opened in `setupHive()`: `auth`, `space-cache`, `window-state`, `pending-uploads` (per-connection AutoMod-held upload IDs), plus the per-profile `accord-session` and `accord-settings`.
- **Networking:** `accordkit` (vendored in-tree at `packages/accordkit`, maintained here). **The firebridge → accordkit swap is complete** — `packages/firebridge` and `firebridge_extensions` no longer exist and nothing in `lib/` imports them (a few doc comments still mention "firebridge" to describe what a controller replaced). Do not try to re-add firebridge.
- **Voice/video/screen share:** `livekit_client` (a local fork at `packages/livekit_client`, see #68) over WebRTC; credentials fetched via accordkit's `client.voice`. See `lib/features/voice/`.
- **Sound effects:** `audioplayers`, with `audioplayers_linux` as a local fork at `packages/audioplayers_linux` whose `create` returns an error instead of aborting the app when GStreamer lacks `playbin` (`gstreamer1.0-plugins-base`); `SoundManager` then falls silent. See its `FORK.md`.
- **Media:** `media_kit` (a local fork at `packages/media_kit`; `media_kit_video` and `video_player_media_kit` stay pinned git forks) / `cached_network_image` / `file_picker` — re-point CDN URLs at the Accord server. The fork defers closing libmpv's wakeup `NativeCallable` until after `mpv_terminate_destroy`; closing it early aborted the process whenever a video attachment was disposed (upstream PR #1424).
- **Riverpod generation is required after changing annotated providers:** run
  `dart run build_runner build -d` once, or keep
  `dart run build_runner watch -d` running while editing them. Client model
  serialization is handwritten; there is no JSON-model generation step.

### Layout

- Universal Links use `https://www.daccord.gg/open/`. Before releasing the iOS entitlement, verify the website association file, regenerated signing profile and physical-device launch; see `docs/app-store-deploy.md`.

```
lib/
  features/        # feature modules: authentication, spaces, channels, messaging,
    <feature>/     #   member, user, admin, server, events, voice, notifications,
      controllers/ #   settings, developer, profiles, updates, ...
      repositories/# data access (accordkit-backed)
      views/       # screens
      models/      # feature models
  shared/          # shared components, models, repositories, utils
  theme/           # theming
  router/          # go_router config
  main.dart        # startup: media_kit, Hive, ProviderScope, ProfileGate, deep links
packages/
  accordkit/       # Accord protocol SDK (REST + gateway + models) — networking layer, maintained here
  livekit_client/  # local fork of livekit_client 2.8.0 (#68 native-release fix) — voice transport
                   #   + RemoteAudioTrack.setVolume (per-participant & stream volume; web sets the <audio> element volume, max 1)
  media_kit/       # local fork of media_kit 1.1.11 (player-dispose SIGABRT fix) — video decode
  audioplayers_linux/ # local fork of audioplayers_linux 4.2.1 (no-GStreamer abort fix) — SFX
  markdown_viewer/ # custom markdown rendering — protocol-agnostic, KEEP
tool/
  store_capture/   # on-demand App Store screenshot harness: a web entry point that
                   #   boots the real app against an offline fixture, plus the
                   #   headless-Chromium driver. Not part of `flutter test`; see
                   #   docs/app-store-deploy.md ("Guideline 2.3.10").
docs/              # product + technical specs (see below)
android/ ios/ web/ windows/ linux/ macos/   # all platform targets present
```

Cross-cutting startup features wired in `lib/main.dart`:
- **Server config:** `lib/features/server/models/accord_server.dart` defines `AccordServer` (`baseUrl`/`gatewayUrl`/`cdnUrl`, derived from a base URL). The live per-server `AccordClient` instances are owned by `AccordAuth` (`lib/features/authentication/repositories/accord_auth.dart`, exposed as `accordAuthProvider`); `lib/features/server/controllers/connections.dart` holds the rail's per-connection UI state (session + status + cached spaces), not the clients.
- **Multi-profile:** the app is wrapped in `AppRestart` for switching between accounts, and `ProfileGate` (the PIN lock) is hosted from the router app's `MaterialApp.builder` via `buildAppShell` (`lib/shared/components/app_shell.dart`) together with the incoming-call banner. Do not wrap `MainWindow` in another `MaterialApp`/Navigator: go_router's navigator must stay the root navigator (#324).
- **Deep links:** `daccord://` URLs (navigate / connect / invite) are parsed via `ServerUri.parseDeepLink()`. Qualified navigation is held by `pendingDeepLinkProvider` until authentication and the owning connection's live space cache are ready; the `/spaces` route then hands channel/message targeting to `AccordHomeScreen`.
- **Web embed:** on web the page's own `?connect=<host>[/<space>]&channel=&invite=` query is converted by `ServerUri.webEntryLink()` into the same connect flow (tokens are never read from the URL). A framed page, or `?embed=1`, runs in embed mode (`embedModeProvider`, `lib/features/embed/`): a compact account column replaces the space rail and startup dialogs are skipped. Production web ships from the rolling `web-latest` prerelease (`web-deploy.yml`); see `docs/administration/embedding.md`.
- **Developer mode:** an MCP server (`mcpServerControllerProvider`) for in-app tooling. HTTP notifications are acknowledged with status 202 and an empty body; see `docs/troubleshooting/common-issues.md` for the local connection settings.

## Domain mapping: Discord → Accord

Bonfire's code uses Discord vocabulary; Accord uses similar-but-distinct terms. When migrating a feature, translate:

| Discord (Bonfire / firebridge) | Accord (accordkit) | Notes |
|--------------------------------|--------------------|-------|
| Guild | **Space** (`AccordSpace`) | server/community |
| Channel | **Channel** (`AccordChannel`) | types: text, voice, forum, category |
| Message | **Message** (`AccordMessage`) | |
| Member | **Member** (`AccordMember`) | |
| User | **User** (`AccordUser`) | |
| Role | **Role** (`AccordRole`) | |
| Snowflake | snowflake (string or int) | accordkit parses leniently |
| Gateway (Discord) | Gateway (Accord) | `wss://<server>/ws?v=1&encoding=json` |
| CDN `cdn.discordapp.com` | `<server>/cdn` | configurable per-server |
| User token / OAuth | Accord token (`Bot`/`User` token type) | sent in REST headers + gateway IDENTIFY |

## AccordKit-Dart: the new networking layer

Vendored in-tree and wired via a path dependency in `pubspec.yaml`:

```yaml
dependencies:
  accordkit:
    path: packages/accordkit
```

The SDK source now lives at `packages/accordkit` and is maintained in this repo (no longer a git dependency on `DaccordProject/accordkit-dart`). Edit it directly here.

Entry point is `AccordClient` (`package:accordkit/accordkit.dart`):

```dart
final client = AccordClient(
  token: token,
  tokenType: 'User',            // or 'Bot'
  baseUrl: 'https://your.accord.server',
  gatewayUrl: 'wss://your.accord.server/ws',
  intents: [GatewayIntents.spaces, GatewayIntents.messages, GatewayIntents.messageContent],
);
client.login(); // opens the gateway
```

- **REST:** namespaced APIs on the client — `client.spaces`, `client.channels`, `client.messages`, `client.members`, `client.roles`, `client.users`, `client.invites`, `client.reactions`, `client.emojis`, `client.auth`, etc. Each call returns a `RestResult` with `.ok`, `.data`, `.error` and `.statusCode`. Rate-limit (429) retry is built in, as is a per-attempt request timeout (`AccordConfig.defaultRequestTimeout`, overridable via `AccordClient(requestTimeout: …)`) that surfaces as a normal `RestResult` failure. Endpoint paths are bare — the `/api/v1` prefix lives on the `AccordRest` base URL.
- **Gateway:** ~50 typed `Stream` properties — `client.onMessageCreate`, `onMessageUpdate`, `onMessageDelete`, `onPresenceUpdate`, `onTypingStart`, `onMemberJoin`, `onChannelCreate`, `onReady`, `onReconnecting`, … plus `onRawEvent`. Wire these into Riverpod controllers the same way Bonfire wires firebridge cache events today (see `lib/features/events/`).
- **Voice:** `client.voice.join(channelId)` / `client.voice.leave(channelId)` return LiveKit credentials (`AccordVoiceServerUpdate` with `livekitUrl` + `token`); the `livekit_client` SDK (`packages/livekit_client`) is the actual transport. State lives in `VoiceConnection` (Riverpod) over a `VoiceSession` that wraps a LiveKit `Room`. Gateway `voice.server_update` events drive credential-refresh reconnects. See `lib/features/voice/`.

The actual wiring: a single gateway dispatcher (`lib/features/events/services/accord_event_handler.dart`, which delegates the message domain to `accord_message_events.dart` and the READY bootstrap to `accord_ready_sync.dart`) subscribes to every gateway stream and calls imperative mutators on the per-feature Riverpod cache controllers (`accord_messages`, `accord_members`, `accord_channels`, …). Those same controllers own the REST reads/writes for their domain, and screens `watch` them. A dedicated per-feature `repositories/` layer exists only for `authentication` (`AccordAuth`, which owns the clients) — elsewhere data access lives in the controllers (and, for some admin/moderation screens, directly in the views).

## Build / run / test

- Public support/privacy URLs live in `lib/shared/app_info.dart`; App Store listing URLs are tracked under `fastlane/metadata/ios/en-US`. Release notes remain generated and ignored. Keep both URL sources aligned.

```bash
flutter pub get
dart run build_runner watch -d        # keep running during dev (codegen)
scripts/codegen.sh --check             # regenerate + verify committed *.g.dart

flutter run --flavor github            # run on a connected device/emulator (Android needs a flavor)
flutter analyze --no-fatal-infos       # lint; --no-fatal-infos keeps inherited Bonfire-style infos non-fatal
flutter test                           # full unit/widget suite; use its reported total
flutter test test/features/voice/voice_logic_test.dart   # run a single test file

# Release builds
# Android has two product flavors (see android/app/build.gradle): `github` (sideload
# APK, keeps the in-app self-updater) and `play` (Play AAB, no self-updater). Android
# builds/runs MUST pass --flavor; other platforms have no flavors.
flutter build apk       --flavor github --no-tree-shake-icons -v          # Android sideload APK
flutter build appbundle --flavor play  --dart-define=APP_STORE=true       # Play Store AAB
flutter build web     --no-tree-shake-icons --release   # Web (JavaScript)
flutter build windows -v
flutter build linux   -v                                # needs libmpv/media_kit & libayatana-appindicator3-dev deps
flutter build ios     --release --no-tree-shake-icons --no-codesign -v
```

CI lives in `.github/workflows/` and is Daccord-native (no OpenBonfire infra):
- `ci.yml` — blocking jobs cover root codegen/analyze/tests, vendored `accordkit`, the full `markdown_viewer` suite, and LiveKit's Android native unit tests. Broader server/UI scenarios remain advisory. The manual `build` job covers Web (JavaScript), Android, unsigned iOS, Linux, macOS and Windows.
- CI and release jobs run on `ubuntu-24.04`, not `ubuntu-latest`: the Linux bundle's glibc baseline follows the build image, and the pinned flutter_webrtc headers don't compile with ubuntu-26.04's clang 21 (`uint32_t` without `<cstdint>`). Move deliberately.
- Every workflow builds with the exact Flutter stable release in `FLUTTER_VERSION`, mirrored in `.fvmrc`; analyze also runs the latest stable. Bump the pin deliberately after smoke-testing a desktop build — an unpinned beta once shipped a broken Linux renderer.
- The blocking `linux-render` job (and a step in the release's Linux build) runs `dist/verify-linux-render.sh`: it launches the release bundle under Xvfb and fails unless every window quadrant is painted, on both the blit and the NVIDIA-style fallback compositor paths. Widget/integration tests can't see engine rendering faults.
- CI also evaluates the Mac upload lane against Fastlane's directory validator (`bundle exec ruby fastlane/test/mac_upload_metadata_test.rb`); upload-only lanes must scope metadata and screenshots to their platform folders.
- CI's `build_artifacts` input defaults to false for reusable calls and true for direct manual runs. Manual store recovery runs the test gates before its selected store build. Both Linux build matrices require `libsecret-1-dev` for secure storage and `libayatana-appindicator3-dev` (`libayatana-appindicator3-1` at runtime) for the system tray; environments without a `StatusNotifierWatcher` tray host gracefully fall back to normal window close.
- `release.yml` — tag-driven (`v*`); validates the tag matches `pubspec.yaml` version, gates on `ci.yml`, builds all platforms, publishes a GitHub Release.
- `windows-signing-smoke.yml` — manual, non-publishing validation of the real Certum SimplySign login, timestamping, and Authenticode trust path.
- `ios-simulator.yml` — manual iPad/iPhone simulator screenshot run for checking real iOS rendering (no signing or secrets needed).
- `release-recovery.yml` — manual re-publish of a completed tagged Release run's verified artifacts when the original publish step failed part-way.

## Migration status

The Discord → Accord migration is **essentially complete**: firebridge is gone, all 50+ feature files use `accordkit`, auth/spaces/channels/messaging/members/roles/voice are implemented, and there are no Discord/Firebase code paths left. Remaining work is **feature-parity polish** against the Godot `daccord` client (reactions, emojis, search, admin edge cases) rather than the wholesale swap.

When in doubt about Accord behaviour, read `packages/accordkit` (the vendored SDK source) and `../daccord` (the reference client's scenes/scripts).

## Conventions

- Match the surrounding code's style; Bonfire is feature-modular — keep new code inside the relevant `lib/features/<feature>/` module.
- Run `scripts/codegen.sh --check` after changing any `@riverpod`-annotated
  file. It regenerates `*.g.dart` and fails with the tracked or untracked paths
  that still need to be committed.
- Documentation is part of the change: authors who alter dependencies,
  generation, build/test commands, CI, or supported behavior must update
  `README.md`, this file, and relevant `docs/` pages in the same PR. Reviewers
  should verify commands against `pubspec.yaml` and workflows rather than copy
  volatile dependency versions or test counts.
- Keep changes minimal and reuse-first; this is a port, not a rewrite.
- Session credential references remain random and profile-local. Platform vault operations share an isolate-wide queue because the Linux backend rewrites the entire vault; see `test/features/authentication/session_credential_vault_test.dart`.
- Auth bodies and each gateway READY carry a per-server `device_fingerprint` (`lib/features/authentication/services/device_fingerprint.dart`): SHA-256 of a stable device id plus the server's endpoint identity; the raw id never leaves the device, and its vault fallback reuses the shared vault queue. Failures omit the field and never block sign-in. Tests asserting auth bodies or READY requests should override `deviceFingerprintProvider`.
- Don't reintroduce Discord endpoints, Discord branding, or Firebase push without explicit instruction.

## Admin onboarding

Registration never grants instance admin; the default General space is owned
by a hidden System account. Any signed-in, non-guest account can create and
own a space (`createOwnedSpace`, `lib/features/spaces/services/create_space.dart`,
via the Add a Server dialog's Create tab). `AccordSession.isAdmin` is refreshed
from every gateway READY (`AccordAuth.syncSelfFromReady`) and saved with
`AccordSessionStore.updateMetadata`, which never changes the active account.
User steps live in `docs/administration/becoming-an-admin.md`.

## Read state

Read-state updates live in `accord_message_events.dart`; READY cursors are
parsed in `accord_ready_sync.dart`. Use `ReadStateController.acknowledge` for
local reads so retries, monotonic cursors and notification dismissal stay
consistent. Details: `docs/notification-read-state-audit.md`.

## Private chat encryption

DMs and group DMs use E2EE v2 (`packages/accordkit/lib/src/e2ee/`): per-device
keys certified by a versioned account key, two-sided link-code approval, and
removal by account-key rotation. Wire formats must stay byte-identical to
`accordserver`; `test/fixtures/e2ee_v2.json` is checked on both sides. The app
UI (setup banner, approval prompt, devices dialog) lives in
`lib/features/messaging/{controllers,views}/private_chat_devices.dart`. Tests
that drive the SDK from widgets must use one account per test: vault access is
serialized per account in a process-wide queue. Live-server coverage:
`ACCORD_E2E_URL=… dart test test/e2ee_live_server_test.dart` in
`packages/accordkit`. Details: `docs/security/private-chat-encryption.md`.

## AutoMod

`lib/features/automod/` owns the policy/review UI and block-before-delete flow.
Keep configuration (`manage_space`), review (`moderate_members`), and stored-file
blocking (effective channel `manage_messages`) separate; instance scope requires
an administrator. `docs/automod.md` documents the client contract. Private
evidence must use the authenticated SDK endpoint and must be cleared on account
changes. Moderator mutations opt out of automatic 429 retry. Tests live in
`test/features/automod/` and `packages/accordkit/test/automod_management_test.dart`.

## Space media, composer and voice behavior

Space settings retain pending image bytes and export bounded PNG crops; banner
previews preserve 16:9 framing. `SpaceMediaCache` evicts only replaced assets and
revisions their provider URLs so mounted rail/settings images refresh. Channel
header management actions use the permission-filtered Space actions menu.
The web composer leaves paste shortcuts to the browser editor; native clients
retain image and large-text clipboard handling. `voiceRelayOnly` is an opt-in
persisted setting passed to LiveKit on initial connection and every reconnect;
it requires TURN support and never falls back to direct candidates on failure.

MCP's optional `space_management` group provides create/update space and
create/update/delete/reorder channel tools. Its schemas and validated handlers
live in `mcp_tools/space_management.dart`; mutations fetch fresh permissions and
return entity data while refreshing caches. See `docs/developer/mcp-space-management.md`.

Saved-account joins use `AccordAuth.ensureConnectionForBaseUrl` and
`joinOnConnection` before requesting credentials. Endpoint identity preserves
transport/port/path boundaries. `pendingServerJoinProvider` retains the invite
through login; `pendingDeepLinkProvider` opens the hydrated space on its account.

YouTube embeds use validated provider URLs and the official iframe API through
the direct `web` dependency. The conditional native implementation offers
external playback. Keep poster/player requests behind explicit consent and
release player resources on visibility/lifecycle changes. `showEmbeds` is a
local preference; the message suppression bit is separate. Server-side author
suppression and asynchronous unfurl policy remain tracked by #352.

### Package-manager distribution

`docs/packaging.md` tracks manifest generation, distribution credentials and
catalogue acceptance. Run `python3 -m unittest discover -s test/packaging -p 'test_*.py'`
for changes to the generator or recipes; CI includes it in Release tooling. Package-managed builds use `--dart-define=PACKAGE_MANAGER=true`;
wrappers can set `DACCORD_PACKAGE_MANAGER`, and Windows installers/Scoop write
`daccord.package-manager` beside the executable. The shared `isSelfUpdateEnabled`
gate disables checks, downloads and staged installation without disabling desktop
Developer Mode. Existing releases predating this gate must not be submitted with
marker-based recipes. Do not advertise catalogue install commands before acceptance.
Collapsed rail folders reuse the size-aware space icon renderer for their first
four resolved members; keep normal and drag previews consistent.

## Curated experiences

`packages/experience_runtime` is the portable bounded WASM host. Guest instructions
and capabilities are allowlisted; broader Wasm/WASI output must fail closed.
`tools/experiences/build_reference.py` reproducibly builds reference packages.
See `docs/experiences/architecture.md` for ABI and lifecycle requirements. Run
`dart test` in the runtime package for changes to validation or execution.

The Arcade lives in `lib/features/experiences`; never put games in the channel
list or pass SDK tokens/sockets to guests. `client.experiences` and
`ExperienceLiveSession` reconcile server-owned revisions for both modes. The
root tests cover package signatures, isolated turn alerts and responsive WASM
frames; CI also gates native/browser runtime tests and reproducible packages.
Run `flutter test test/features/experiences` after changing the trusted host.

The coordinated master-server workflow runs immutable community/client fixtures
with `tools/experiences/run_fixture.py` and the actual client game API/host.
It runs in the private master repository so that source stays private. The
client's runtime gate tests Dart VM, browser JavaScript and browser Dart WASM.
See `docs/experiences/validation.md` to reproduce the full stack locally.
