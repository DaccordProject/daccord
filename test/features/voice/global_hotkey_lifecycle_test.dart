import 'dart:async';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/hotkey_keycode_map.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/views/global_hotkey_status_banner.dart';
import 'package:bonfire/features/voice/views/voice_settings_screen.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Controllable fake [GlobalHotkeyBackend] for lifecycle and UI tests.
class _FakeGlobalHotkeyBackend extends GlobalHotkeyBackend {
  _FakeGlobalHotkeyBackend({
    required this.status,
    this.grantOnStart = true,
  });

  GlobalHotkeyStatus status;
  bool grantOnStart;

  final _events = StreamController<GlobalHotkeyEvent>.broadcast();
  final startedConfigs = <GlobalHotkeyConfig>[];
  int stopCalls = 0;
  int disposeCalls = 0;
  int requestPermissionCalls = 0;
  int openPermissionSettingsCalls = 0;

  bool _active = false;
  bool _watchesPtt = false;
  bool _watchesChords = false;

  @override
  GlobalHotkeyBackendKind get kind => status.backend;

  @override
  bool get isActive => _active;

  @override
  bool get watchesPushToTalk => _active && _watchesPtt;

  @override
  bool get watchesVoiceChords => _active && _watchesChords;

  @override
  Stream<GlobalHotkeyEvent> get events => _events.stream;

  void emit(GlobalVoiceAction action, {bool pressed = true}) {
    _events.add(GlobalHotkeyEvent(action: action, pressed: pressed));
  }

  @override
  Future<GlobalHotkeyStatus> checkStatus() async => status;

  @override
  Future<GlobalHotkeyStatus> start(GlobalHotkeyConfig config) async {
    startedConfigs.add(config);
    if (!grantOnStart || !status.isAvailable || config.isEmpty) {
      _active = false;
      _watchesPtt = false;
      _watchesChords = false;
      return status;
    }
    _active = true;
    _watchesPtt = config.pushToTalkUsage != null;
    _watchesChords = config.toggleMute != null || config.toggleDeafen != null;
    return status;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _active = false;
    _watchesPtt = false;
    _watchesChords = false;
  }

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls++;
    return status.isAvailable;
  }

  @override
  Future<bool> openPermissionSettings() async {
    openPermissionSettingsCalls++;
    return true;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await stop();
    if (!_events.isClosed) await _events.close();
  }
}

class _FakeSession extends VoiceSession {
  final pttEnabledCalls = <bool>[];
  final pttPressedCalls = <bool>[];
  final deafenCalls = <bool>[];
  final micToggles = <bool>[];

  @override
  Future<void> connect(
    String url,
    String token, {
    bool selfMute = false,
    bool selfDeaf = false,
    bool relayOnly = false,
    String? audioInputDeviceId,
    String? audioOutputDeviceId,
    int outputVolume = 100,
    int inputVolume = 100,
    Map<String, int>? userVolumes,
    VoiceAudioOptions? audio,
  }) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> setMicEnabled(bool enabled) async {
    micToggles.add(enabled);
    return null;
  }

  @override
  Future<void> setDeafened(bool deafened) async {
    deafenCalls.add(deafened);
  }

  @override
  Future<void> setPushToTalk(bool enabled) async {
    pttEnabledCalls.add(enabled);
  }

  @override
  Future<void> setPushToTalkPressed(bool pressed) async {
    pttPressedCalls.add(pressed);
  }

  @override
  Future<void> dispose() async {}
}

class _FakeAccordAuth extends AccordAuth {
  _FakeAccordAuth(this._client);
  final AccordClient _client;

  @override
  AccordAuthState build() => const AccordAuthLoggedOut();

  @override
  AccordClient? clientForKey(String key) =>
      key == 'server-key' ? _client : null;
}

class _ActiveConnections extends ConnectionsController {
  @override
  ConnectionsState build() => const ConnectionsState(activeKey: 'server-key');
}

class _MemorySettingsController extends SettingsController {
  _MemorySettingsController(this._initial);
  final AccordSettings _initial;

  @override
  AccordSettings build() => _initial;

  @override
  void setPushToTalk(bool enabled) =>
      state = state.copyWith(pushToTalk: enabled);

  @override
  void setPushToTalkKey(int usbHidUsage, String label) => state = state.copyWith(
    pushToTalkKey: usbHidUsage,
    pushToTalkKeyLabel: label,
  );

  @override
  void setMuteHotkey(GlobalHotkeyChord? chord) => state = chord == null
      ? state.copyWith(clearMuteHotkey: true)
      : state.copyWith(muteHotkey: chord);

  @override
  void setDeafenHotkey(GlobalHotkeyChord? chord) => state = chord == null
      ? state.copyWith(clearDeafenHotkey: true)
      : state.copyWith(deafenHotkey: chord);
}

AccordClient _voiceClient() {
  final responder = MockClient((request) async {
    final isJoin =
        request.method == 'POST' &&
        request.url.path.endsWith('/channels/c1/voice/join');
    final body = isJoin
        ? jsonEncode({
            'space_id': 's1',
            'channel_id': 'c1',
            'backend': 'livekit',
            'livekit_url': 'wss://livekit.example',
            'token': 'lk-token',
          })
        : '[]';
    return http.Response(body, 200, headers: {'content-type': 'application/json'});
  });
  return AccordClient(
    token: 'tok',
    baseUrl: 'https://accord.example',
    gatewayUrl: 'wss://accord.example/ws',
    httpClient: responder,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    soundManager.enabled = false;
  });

  tearDown(() {
    debugGlobalHotkeyBackendFactory = null;
  });

  group('VoiceController global hotkey lifecycle', () {
    testWidgets('starts on join, drives PTT/Mute/Deafen, and stops on leave/dispose', (
      tester,
    ) async {
      final fakeBackend = _FakeGlobalHotkeyBackend(
        status: const GlobalHotkeyStatus(
          availability: GlobalHotkeyAvailability.available,
          backend: GlobalHotkeyBackendKind.windows,
        ),
      );
      debugGlobalHotkeyBackendFactory = () => fakeBackend;

      final session = _FakeSession();
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(() => _FakeAccordAuth(_voiceClient())),
          connectionsControllerProvider.overrideWith(_ActiveConnections.new),
          settingsControllerProvider.overrideWith(
            () => _MemorySettingsController(
              const AccordSettings(pushToTalk: true),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(voiceControllerProvider.notifier);
      notifier.debugSession = session;

      // Idle before joining: global watcher must NOT start.
      expect(fakeBackend.startedConfigs, isEmpty);
      expect(notifier.isWatchingGlobalHotkeys, isFalse);

      // Join activates global hotkeys.
      await notifier.join('c1', 's1');
      await tester.pump();

      expect(fakeBackend.startedConfigs, hasLength(1));
      expect(
        fakeBackend.startedConfigs.single.pushToTalkUsage,
        kDefaultPushToTalkKey,
      );
      expect(notifier.isWatchingGlobalHotkeys, isTrue);
      expect(notifier.watchesPushToTalkGlobally, isTrue);
      expect(notifier.watchesVoiceChordsGlobally, isTrue);

      // Global PTT press opens mic immediately; release closes after delay.
      fakeBackend.emit(GlobalVoiceAction.pushToTalk, pressed: true);
      await tester.pump();
      expect(session.pttPressedCalls, [true]);

      fakeBackend.emit(GlobalVoiceAction.pushToTalk, pressed: false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(session.pttPressedCalls, [true]); // still inside release delay
      await tester.pump(pushToTalkReleaseDelay);
      expect(session.pttPressedCalls, [true, false]);

      // Global Mute & Deafen chords toggle voice state.
      fakeBackend.emit(GlobalVoiceAction.toggleMute, pressed: true);
      await tester.pump();
      expect(container.read(voiceControllerProvider).selfMute, isTrue);

      fakeBackend.emit(GlobalVoiceAction.toggleDeafen, pressed: true);
      await tester.pump();
      expect(container.read(voiceControllerProvider).selfDeaf, isTrue);

      // Changing settings mid-call re-syncs backend config.
      container
          .read(settingsControllerProvider.notifier)
          .setPushToTalk(false);
      await tester.pump();
      expect(fakeBackend.startedConfigs, hasLength(2));
      expect(fakeBackend.startedConfigs.last.pushToTalkUsage, isNull);

      // Leave stops the global backend cleanly.
      await notifier.leave();
      await tester.pump();
      expect(fakeBackend.stopCalls, greaterThanOrEqualTo(1));
      expect(notifier.isWatchingGlobalHotkeys, isFalse);

      // Subsequent stray events while disconnected are ignored.
      fakeBackend.emit(GlobalVoiceAction.toggleMute, pressed: true);
      await tester.pump();
      expect(container.read(voiceControllerProvider).selfMute, isFalse);

      container.dispose();
      await tester.pump();
      expect(fakeBackend.disposeCalls, 1);
    });

    testWidgets('stops watcher on forced disconnect', (tester) async {
      final fakeBackend = _FakeGlobalHotkeyBackend(
        status: const GlobalHotkeyStatus(
          availability: GlobalHotkeyAvailability.available,
          backend: GlobalHotkeyBackendKind.linuxX11,
        ),
      );
      debugGlobalHotkeyBackendFactory = () => fakeBackend;

      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(() => _FakeAccordAuth(_voiceClient())),
          connectionsControllerProvider.overrideWith(_ActiveConnections.new),
          settingsControllerProvider.overrideWith(
            () => _MemorySettingsController(const AccordSettings()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(voiceControllerProvider.notifier);
      notifier.debugSession = _FakeSession();

      await notifier.join('c1', 's1');
      await tester.pump();
      expect(notifier.isWatchingGlobalHotkeys, isTrue);

      notifier.handleForcedDisconnect('c1');
      await tester.pump();
      expect(notifier.isWatchingGlobalHotkeys, isFalse);
      expect(fakeBackend.stopCalls, greaterThanOrEqualTo(1));
      container.dispose();
      await tester.pump();
    });

    testWidgets(
      'falls back to in-app focus-only shortcuts when backend is unavailable',
      (tester) async {
        final fakeBackend = _FakeGlobalHotkeyBackend(
          status: const GlobalHotkeyStatus(
            availability: GlobalHotkeyAvailability.permissionRequired,
            backend: GlobalHotkeyBackendKind.macos,
          ),
          grantOnStart: false,
        );
        debugGlobalHotkeyBackendFactory = () => fakeBackend;

        final session = _FakeSession();
        final container = ProviderContainer(
          overrides: [
            accordAuthProvider.overrideWith(
              () => _FakeAccordAuth(_voiceClient()),
            ),
            connectionsControllerProvider.overrideWith(_ActiveConnections.new),
            settingsControllerProvider.overrideWith(
              () => _MemorySettingsController(
                AccordSettings(
                  pushToTalk: true,
                  muteHotkey: GlobalHotkeyChord(
                    usbHidUsage: PhysicalKeyboardKey.f9.usbHidUsage,
                    label: 'F9',
                  ),
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(voiceControllerProvider.notifier);
        notifier.debugSession = session;

        await notifier.join('c1', 's1');
        await tester.pump();

        expect(notifier.isWatchingGlobalHotkeys, isFalse);
        expect(notifier.globalHotkeyStatus?.needsPermission, isTrue);

        // In-app focus-only F9 toggles mute when global backend is inactive.
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.f9,
          physicalKey: PhysicalKeyboardKey.f9,
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.f9,
          physicalKey: PhysicalKeyboardKey.f9,
        );
        await tester.pump();
        expect(container.read(voiceControllerProvider).selfMute, isTrue);

        // Pressing F9 again unmutes so push-to-talk is armed again.
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.f9,
          physicalKey: PhysicalKeyboardKey.f9,
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.f9,
          physicalKey: PhysicalKeyboardKey.f9,
        );
        await tester.pump();
        expect(container.read(voiceControllerProvider).selfMute, isFalse);

        // In-app focus-only PTT key works while focused.
        session.pttPressedCalls.clear();
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
        );
        await tester.pump();
        expect(session.pttPressedCalls, [true]);
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
        );
        await tester.pump(pushToTalkReleaseDelay);
        expect(session.pttPressedCalls, [true, false]);

        await notifier.leave();
        container.dispose();
        await tester.pump();
      },
    );
  });

  group('GlobalHotkeyStatusBanner & VoiceSettingsScreen UI', () {
    Widget wrapBanner(Widget child) => MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(body: child),
    );

    testWidgets('shows macOS Input Monitoring banner with Settings & Recheck actions', (
      tester,
    ) async {
      var openedSettings = false;
      var rechecked = false;

      await tester.pumpWidget(
        wrapBanner(
          GlobalHotkeyStatusBanner(
            status: const GlobalHotkeyStatus(
              availability: GlobalHotkeyAvailability.permissionRequired,
              backend: GlobalHotkeyBackendKind.macos,
            ),
            onOpenPermissionSettings: () => openedSettings = true,
            onRecheckStatus: () => rechecked = true,
          ),
        ),
      );

      expect(find.text('Input Monitoring permission required'), findsOneWidget);
      expect(
        find.byKey(const Key('open-input-monitoring-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('recheck-hotkey-permission-button')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('open-input-monitoring-button')));
      await tester.tap(find.byKey(const Key('recheck-hotkey-permission-button')));
      expect(openedSettings, isTrue);
      expect(rechecked, isTrue);
    });

    testWidgets('shows Wayland portal unavailable notice without permission button', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapBanner(
          const GlobalHotkeyStatusBanner(
            status: GlobalHotkeyStatus(
              availability: GlobalHotkeyAvailability.portalUnavailable,
              backend: GlobalHotkeyBackendKind.linuxWaylandPortal,
            ),
          ),
        ),
      );

      expect(
        find.text('Wayland GlobalShortcuts portal unavailable'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('open-input-monitoring-button')),
        findsNothing,
      );
    });

    testWidgets('shows active backend name when available', (tester) async {
      await tester.pumpWidget(
        wrapBanner(
          const GlobalHotkeyStatusBanner(
            status: GlobalHotkeyStatus(
              availability: GlobalHotkeyAvailability.available,
              backend: GlobalHotkeyBackendKind.linuxX11,
            ),
          ),
        ),
      );

      expect(
        find.text('Global hotkeys available (Linux X11)'),
        findsOneWidget,
      );
    });

    testWidgets('VoiceSettingsScreen displays status banner and hotkey controls', (
      tester,
    ) async {
      final fakeBackend = _FakeGlobalHotkeyBackend(
        status: const GlobalHotkeyStatus(
          availability: GlobalHotkeyAvailability.permissionRequired,
          backend: GlobalHotkeyBackendKind.macos,
        ),
        grantOnStart: false,
      );
      debugGlobalHotkeyBackendFactory = () => fakeBackend;

      tester.view.physicalSize = const Size(600, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              () => _MemorySettingsController(const AccordSettings()),
            ),
            voiceControllerProvider.overrideWith(_IdleVoice.new),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: const VoiceSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('INPUT MODE & HOTKEYS'), findsOneWidget);
      expect(
        find.byKey(const Key('global-hotkey-status-banner')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('push-to-talk-switch')), findsOneWidget);
      expect(find.byKey(const Key('push-to-talk-key')), findsOneWidget);
      expect(find.byKey(const Key('mute-hotkey-tile')), findsOneWidget);
      expect(find.byKey(const Key('deafen-hotkey-tile')), findsOneWidget);

      await tester.tap(find.byKey(const Key('open-input-monitoring-button')));
      await tester.pump();
      expect(fakeBackend.requestPermissionCalls, 1);
      expect(fakeBackend.openPermissionSettingsCalls, 1);
    });
  });
}

class _IdleVoice extends VoiceController {
  @override
  VoiceConnection build() => const VoiceConnection();
}
