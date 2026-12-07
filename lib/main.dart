import 'dart:async';
import 'dart:ui';

import 'package:app_links/app_links.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/authentication/utils/hive.dart';
import 'package:bonfire/features/embed/embed_mode.dart';
import 'package:bonfire/features/notifications/controllers/background_connection.dart';
import 'package:bonfire/features/notifications/services/notification.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/notifications/services/taskbar_badge.dart';
import 'package:bonfire/features/onboarding/views/onboarding_tour.dart';
import 'package:bonfire/features/updates/views/release_notes_dialog.dart';
import 'package:bonfire/features/profiles/views/app_restart.dart';
import 'package:bonfire/features/profiles/services/profile_store.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/services/deep_link_navigation.dart';
import 'package:bonfire/features/server/utils/server_uri.dart';
import 'package:bonfire/features/server/views/add_server_dialog.dart';
import 'package:bonfire/features/server/services/federation_join.dart';
import 'package:bonfire/features/server/views/federation_join_confirmation.dart';
import 'package:bonfire/features/developer/controllers/mcp_server_controller.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/router/controller.dart';
import 'package:bonfire/shared/app_info.dart';
import 'package:bonfire/shared/utils/in_app_links.dart';
import 'package:bonfire/shared/components/app_lifecycle_ticker_mode.dart';
import 'package:bonfire/shared/components/app_shell.dart';
import 'package:bonfire/shared/services/desktop_tray.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/desktop_window.dart';
import 'package:bonfire/theme/app_theme.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';
import 'package:bonfire/shared/utils/web_utils/web_utils.dart'
    if (dart.library.io) 'package:bonfire/shared/utils/web_utils/non_web_utils.dart';

/// Deep link passed on the process command line (e.g. Linux desktop launcher
/// `Exec=daccord %u`). Consumed at most once by [MainWindow] if `app_links`
/// missed the cold-start URI (on Linux, `GApplication::command-line` can fire
/// before Dart registers the `gtk/application` MethodChannel).
Uri? _pendingLaunchDeepLink;

void main(List<String> args) async {
  debugPrint("Starting app...");
  _pendingLaunchDeepLink = ServerUri.extractDeepLinkFromArgs(args);

  // #68: on Linux, make livekit_client *leak* native WebRTC resources instead of
  // freeing them on disconnect. Freeing the native MediaStreamTrack / audio
  // source / PeerConnection tears down state inside the prebuilt libwebrtc.so
  // that heap-corrupts on Linux (use-after-free in the PulseAudio capture thread;
  // "corrupted size vs. prev_size" on PeerConnection dispose), crashing the app
  // on every voice channel leave/switch. The leak is bounded per session and
  // reclaimed by the OS at process exit — a far better trade than a hard crash.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    lk.kLiveKitSkipNativeRelease = true;
  }

  _silenceFlutterWebrtcStreamCancelNoise();
  _silenceLiveKitAsyncErrors();

  initializePlatform();

  // Register media_kit as package:video_player's backend everywhere except iOS.
  // iOS has no media_kit_libs_ios_video (see pubspec.yaml — libmpv's
  // fork/execve and OpenGL ES references got 0.2.6 rejected under App Store
  // guideline 2.5.1), so there is no libmpv to initialise there; video_player
  // falls through to its stock AVFoundation implementation instead.
  VideoPlayerMediaKit.ensureInitialized(
    android: true,
    iOS: false,
    macOS: true,
    windows: true,
    linux: true,
    web: true,
  );

  WidgetsFlutterBinding.ensureInitialized();

  // Load the build's version into kAppVersion before anything reads it (update
  // checker, error reporting, MCP serverInfo). Single bundled-metadata read, no
  // network; self-guarded so it can't block startup.
  await initAppInfo();

  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.edgeToEdge,
    overlays: [SystemUiOverlay.top],
  );

  // Local storage must be ready before the widget tree reads its boxes, so this
  // stays awaited — but guard it. A throw here (e.g. a corrupt Hive box) would
  // otherwise abort main() before runApp(), so the OS never gets a first frame
  // and the launch splash hangs forever with nothing surfaced. Catching lets
  // the UI render and report instead of silently sticking on the splash.
  try {
    await setupHive();
  } catch (e, st) {
    debugPrint('setupHive failed during startup: $e\n$st');
  }

  // Restore the last desktop window size/position before the first frame
  // (no-op on web/mobile). Guarded so a window-manager failure can't block
  // startup.
  try {
    await setupDesktopWindow();
  } catch (e, st) {
    debugPrint('setupDesktopWindow failed during startup: $e\n$st');
  }

  // No bootstrap `MaterialApp` around [MainWindow]: the device-profile PIN gate
  // lives inside the router app's builder (see `buildAppShell`), so go_router's
  // navigator is the app's *root* navigator. A second Navigator out here is
  // where `rootNavigator: true` lookups end up, and it has neither the app
  // theme nor the incoming-call banner — the DM call view pushed into it
  // blanked and rings were hidden under dialogs (#324).
  // Decided once per page load; see lib/features/embed/embed_mode.dart.
  final embed = detectEmbedMode();
  runApp(
    AppRestart(
      child: ProviderScope(
        overrides: [embedModeProvider.overrideWithValue(embed)],
        child: const AppLifecycleTickerMode(child: MainWindow()),
      ),
    ),
  );

  // Non-critical platform init runs *after* the first frame so a slow or
  // throwing platform channel can never block startup. This is the failure mode
  // that stuck Windows (#70) and Android on the launch splash: main() awaited
  // initializeNotifications() before runApp(), so one plugin throw hung the app.
  unawaited(_initBackgroundServices());
}

/// Best-effort init for services the UI doesn't need to render its first frame.
/// Each step is isolated so one failing plugin can't take down the others — or
/// startup. Both call sites already no-op until their service is initialized.
Future<void> _initBackgroundServices() async {
  try {
    await initializeNotifications();
  } catch (e, st) {
    debugPrint('initializeNotifications failed: $e\n$st');
  }
  try {
    soundManager.init();
  } catch (e, st) {
    debugPrint('soundManager.init failed: $e\n$st');
  }
  try {
    await setupDesktopTray();
  } catch (e, st) {
    debugPrint('setupDesktopTray failed: $e\n$st');
  }
}

/// flutter_webrtc throws an uncaught `PlatformException("No active stream to
/// cancel")` from inside its own EventChannel teardown when a PeerConnection's
/// event stream is cancelled after the native sink is already gone — a known
/// upstream bug that's harmless (the stream is being disposed anyway). It fires
/// on every voice disconnect / LiveKit room dispose and otherwise dumps a full
/// stack to the console each time. Swallow exactly that error and forward
/// everything else to the default handler.
void _silenceFlutterWebrtcStreamCancelNoise() {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    final exception = details.exception;
    if (exception is PlatformException &&
        exception.message == 'No active stream to cancel') {
      return;
    }
    previous?.call(details);
  };
}

/// The LiveKit SDK fires internal timeouts as uncaught async errors when the
/// SFU accepts the socket but never completes the join handshake — e.g.
/// `Room._onParticipantUpdateEvent` waits up to 10s for a `RoomConnectedEvent`
/// and a stalled publish raises a `TrackPublishException`. These escape to the
/// root zone (not [FlutterError.onError]) and would otherwise dump a full stack
/// on every flaky connect. We've already degraded the voice flow to stay
/// responsive (bounded connect, non-blocking media setup), so swallow exactly
/// the SDK's own [lk.LiveKitException]s here and forward everything else.
void _silenceLiveKitAsyncErrors() {
  final previous = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    if (error is lk.LiveKitException) {
      debugPrint('Swallowed LiveKit async error: $error');
      return true;
    }
    return previous?.call(error, stack) ?? false;
  };
}

class MainWindow extends ConsumerStatefulWidget {
  const MainWindow({super.key});

  @override
  ConsumerState<MainWindow> createState() => _MainWindowState();
}

class _MainWindowState extends ConsumerState<MainWindow> {
  StreamSubscription<Uri>? _linkSub;
  bool _deepLinkResolutionScheduled = false;

  @override
  void initState() {
    super.initState();
    _initDeepLinks();
    InAppLinks.register(_handleUri);
    // An embedded chat room is someone else's page: no app tour or release
    // notes on top of it.
    if (ref.read(embedModeProvider)) return;
    // First-launch walkthrough (#175). It snapshots "is this a fresh install?"
    // before sign-in persists a session, then waits for sign-in before showing
    // anything. A no-op on every later launch, and on installs that predate it.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybeShowOnboardingOnStartup(ref),
    );
    // Post-update "What's new" notes (#183): shown once per new version, after
    // sign-in. A no-op on a first install or an unchanged version.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => maybeShowReleaseNotesOnStartup(ref),
    );
  }

  @override
  void dispose() {
    InAppLinks.unregister(_handleUri);
    _linkSub?.cancel();
    super.dispose();
  }

  /// Listens for `daccord://` deep links (cold-start and while running).
  /// Connect/invite links use the Add-a-Server flow; navigation destinations
  /// stay pending until their authenticated connection cache is ready.
  Future<void> _initDeepLinks() async {
    // On web the only "link" is the page's own URL, and the client is never
    // served at the /open/ launcher path, so read its `?connect=` entry instead
    // (see docs/administration/embedding.md).
    if (kIsWeb) {
      final entry = ServerUri.webEntryLink(Uri.base);
      if (entry != null) _handleUri(entry);
      return;
    }
    final links = AppLinks();
    Uri? initial;
    try {
      initial = await links.getInitialLink();
    } catch (_) {
      // No initial link / unsupported platform.
    }
    if (!mounted) return;

    // Consume any command-line deep link once so profile switches (AppRestart)
    // never replay the launch URI.
    final launchLink = _pendingLaunchDeepLink;
    _pendingLaunchDeepLink = null;

    // AppLinks.uriLinkStream replays the platform's initial link on subscribe
    // across Android, iOS, macOS, Windows, Linux, and web. Subscribe once so
    // cold-start links aren't dispatched twice, and fall back to launchLink
    // when the plugin missed a cold-start CLI argument (Linux).
    _linkSub = links.uriLinkStream.listen(_handleUri, onError: (_) {});
    if (initial == null && launchLink != null) {
      _handleUri(launchLink);
    }
  }

  void _handleUri(Uri uri) {
    final parsed = ServerUri.parseDeepLink(uri.toString());
    if (parsed == null) return;
    // Opening a daccord:// link restores a tray-hidden desktop window.
    unawaited(restoreDesktopWindow());

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      switch (parsed.route) {
        case 'navigate':
          final destination = PendingDeepLinkDestination.fromParsed(parsed);
          if (destination == null) break;
          ref.read(pendingDeepLinkProvider.notifier).hold(destination);
          if (ref.read(accordAuthProvider) is! AccordAuthLoggedIn) {
            routerController.go('/login');
          }
          _scheduleDeepLinkResolution();
          break;
        case 'federate':
          // Join a space homed on a remote server through the active
          // connection. Requires being signed in (federation is server-to
          // -server); otherwise route to login.
          final authState = ref.read(accordAuthProvider);
          if (authState is! AccordAuthLoggedIn) {
            routerController.go('/login');
            break;
          }
          final domain = parsed.domain;
          final spaceId = parsed.spaceId;
          final ctx = rootNavigatorKey.currentContext;
          if (domain == null ||
              spaceId == null ||
              ctx == null ||
              !ctx.mounted) {
            break;
          }
          final session = authState.session;
          final outcome = await confirmFederatedDeepLinkJoin(
            ctx,
            activeAccount:
                '${session.username} (${session.userId}) on '
                '${session.server.homeDomain}',
            domain: domain,
            spaceId: spaceId,
            join: () =>
                joinFederatedSpace(ref, authState.client, domain, spaceId),
          );
          if (outcome == null) break;
          if (outcome.error == null) {
            routerController.go('/spaces');
          } else {
            if (ctx.mounted) showInfoSnack(ctx, outcome.error!);
          }
          break;
        case 'connect':
        case 'invite':
          final auth = ref.read(accordAuthProvider.notifier);
          // Settle startup first so restoring the former active account cannot
          // navigate over this join or replace the user's chosen connection.
          await auth.restoreSession();
          if (!mounted) return;
          final base = parsed.server?.baseUrl;
          if (base == null) break;
          try {
            final key = await auth.ensureConnectionForBaseUrl(base);
            if (!mounted) return;
            if (key != null) {
              final outcome = await auth.joinOnConnection(
                key,
                spaceId: parsed.spaceName,
                invite: parsed.invite,
              );
              if (!mounted) return;
              if (outcome.error != null) {
                final ctx = rootNavigatorKey.currentContext;
                if (ctx != null && ctx.mounted)
                  showInfoSnack(ctx, outcome.error!);
                break;
              }
              final destination = outcome.spaceId == null
                  ? PendingDeepLinkDestination.fromParsed(parsed)
                  : PendingDeepLinkDestination(
                      serverBaseUrl: base,
                      spaceId: outcome.spaceId,
                      channelId: outcome.channelId ?? parsed.channelId,
                      channelName: parsed.channelName,
                    );
              if (destination != null) {
                ref.read(pendingDeepLinkProvider.notifier).hold(destination);
              }
              auth.setActiveServer(key);
              routerController.go('/spaces');
              _scheduleDeepLinkResolution();
              break;
            }
          } catch (error) {
            final ctx = rootNavigatorKey.currentContext;
            if (ctx != null && ctx.mounted) {
              showInfoSnack(ctx, 'Could not use the saved account: $error');
            }
            break;
          }
          final loggedIn = ref.read(accordAuthProvider) is AccordAuthLoggedIn;
          if (loggedIn) {
            // Allow restore's login-to-home frame to finish before opening a
            // dialog owned by the root navigator.
            await WidgetsBinding.instance.endOfFrame;
            if (!mounted) return;
            final ctx = rootNavigatorKey.currentContext;
            if (ctx != null && ctx.mounted) {
              showAddServerDialog(
                ctx,
                initialUrl: uri.toString(),
                autoConnect: true,
              );
            }
          } else {
            ref.read(pendingServerJoinProvider.notifier).hold(parsed);
            ProfileStore.sessionBox.put('last-server', base);
            routerController.go('/login');
          }
          break;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleDeepLinkResolution() {
    if (_deepLinkResolutionScheduled) return;
    _deepLinkResolutionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _deepLinkResolutionScheduled = false;
      if (mounted) _resolvePendingDeepLink();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _resolvePendingDeepLink() {
    if (ref.read(accordAuthProvider) is! AccordAuthLoggedIn) return;
    final pending = ref.read(pendingDeepLinkProvider);
    if (pending == null) return;
    final resolution = resolveDeepLinkDestination(
      pending,
      ref.read(connectionsControllerProvider),
    );
    switch (resolution) {
      case DeepLinkWaiting():
        return;
      case DeepLinkUnavailable(:final message):
        ref.read(pendingDeepLinkProvider.notifier).clear();
        final context = rootNavigatorKey.currentContext;
        if (context != null && context.mounted) {
          showInfoSnack(context, message);
        }
        return;
      case DeepLinkResolved(:final destination):
        ref.read(pendingDeepLinkProvider.notifier).clear();
        ref
            .read(accordAuthProvider.notifier)
            .setActiveServer(destination.serverKey);
        routerController.go(destination.route.toString());
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accordAuthProvider, (_, _) => _scheduleDeepLinkResolution());
    ref.listen(
      connectionsControllerProvider,
      (_, _) => _scheduleDeepLinkResolution(),
    );
    ref.listen(
      pendingDeepLinkProvider,
      (_, _) => _scheduleDeepLinkResolution(),
    );
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ),
    );

    // Select only the fields this widget reads so unrelated settings writes
    // (drafts, last selection, recent emoji) don't rebuild the whole app.
    final settings = ref.watch(
      settingsControllerProvider.select(
        (s) => (
          soundsEnabled: s.soundsEnabled,
          sfxVolume: s.sfxVolume,
          disabledSounds: s.disabledSounds,
          themePreset: s.themePreset,
          accentColor: s.accentColor,
          uiScale: s.uiScale,
          uiSaturation: s.uiSaturation,
          reducedMotion: s.reducedMotion,
        ),
      ),
    );
    // Keep the local MCP server controller alive so it starts/stops with the
    // Developer Mode + MCP settings (desktop-only; a no-op on web).
    ref.watch(mcpServerControllerProvider);
    // Keep the Android background-connection service controller alive so the
    // foreground service starts/stops with the "Background connection" setting
    // and login state (a no-op on every other platform and on Play builds).
    ref.watch(backgroundConnectionControllerProvider);
    // Keep the desktop taskbar/dock unread badge alive so it tracks unread
    // state live, including while the window is minimised (no-op on web/mobile).
    ref.watch(taskbarBadgeControllerProvider);
    // Keep the desktop system tray / menu bar controller alive so close-to-tray
    // and voice quick-toggles stay in sync (no-op on web/mobile).
    ref.watch(desktopTrayControllerProvider);
    soundManager.enabled = settings.soundsEnabled;
    soundManager.volume = settings.sfxVolume;
    soundManager.disabledSounds = settings.disabledSounds.toSet();
    final theme = buildAppTheme(
      settings.themePreset,
      accent: settings.accentColor == null
          ? null
          : Color(settings.accentColor!),
    );

    return MaterialApp.router(
      title: 'Daccord',
      theme: theme,
      darkTheme: theme,
      routerConfig: routerController,
      // Accessibility prefs (UI scale, saturation, reduced motion), the
      // device-profile PIN gate and the incoming-call banner all sit in the
      // builder, above every route. See [buildAppShell] for why the gate must
      // live *here* rather than in a wrapping MaterialApp (#324).
      builder: (context, child) => buildAppShell(
        context,
        child,
        uiScale: settings.uiScale,
        uiSaturation: settings.uiSaturation,
        reducedMotion: settings.reducedMotion,
      ),
    );
  }
}
