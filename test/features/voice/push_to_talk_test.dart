import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/views/push_to_talk_button.dart';
import 'package:bonfire/features/voice/views/voice_bar.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _RecordingPttSession extends VoiceSession {
  final pttModeCalls = <bool>[];
  final pttPressedCalls = <bool>[];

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
  Future<String?> setMicEnabled(bool enabled) async => null;

  @override
  Future<void> setPushToTalk(bool enabled) async {
    pttModeCalls.add(enabled);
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
  void setPushToTalkKey(int usbHidUsage, String label) {
    final trimmed = label.trim();
    state = state.copyWith(
      pushToTalkKey: usbHidUsage,
      pushToTalkKeyLabel: trimmed.isEmpty ? '?' : trimmed,
    );
  }
}

class _RecordingVoiceController extends VoiceController {
  _RecordingVoiceController(this._initial);
  final VoiceConnection _initial;
  final pttPresses = <bool>[];

  @override
  VoiceConnection build() => _initial;

  @override
  void setMute(bool muted) => state = state.copyWith(selfMute: muted);

  @override
  void setPushToTalkPressed(bool pressed) {
    pttPresses.add(pressed);
    state = state.copyWith(pushToTalkActive: pressed);
  }
}

AccordClient _mockVoiceClient() {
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
    return http.Response(
      body,
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  return AccordClient(
    token: 'test-token',
    tokenType: 'Bearer',
    baseUrl: 'https://accord.example',
    gatewayUrl: 'wss://accord.example/ws',
    httpClient: responder,
  );
}

Future<
  ({
    ProviderContainer container,
    _RecordingPttSession session,
    VoiceController voice,
    SettingsController settings,
  })
>
_pumpVoiceApp(
  WidgetTester tester, {
  AccordSettings initialSettings = const AccordSettings(
    pushToTalk: true,
    voiceAfkTimeoutMinutes: 0,
  ),
  Widget? child,
}) async {
  final client = _mockVoiceClient();
  addTearDown(client.dispose);

  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWith(() => _FakeAccordAuth(client)),
      connectionsControllerProvider.overrideWith(_ActiveConnections.new),
      settingsControllerProvider.overrideWith(
        () => _MemorySettingsController(initialSettings),
      ),
    ],
  );
  addTearDown(container.dispose);

  final session = _RecordingPttSession();
  final voice = container.read(voiceControllerProvider.notifier)
    ..debugSession = session;
  final settings = container.read(settingsControllerProvider.notifier);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(body: child ?? const SizedBox.shrink()),
      ),
    ),
  );
  await tester.pump();
  await voice.join('c1', 's1');
  await tester.pump();

  return (
    container: container,
    session: session,
    voice: voice,
    settings: settings,
  );
}

void main() {
  tearDown(() => soundManager.voiceSessionActive = false);

  group('VoiceController push-to-talk transitions', () {
    testWidgets(
      'press opens immediately and release waits for pushToTalkReleaseDelay',
      (tester) async {
        final h = await _pumpVoiceApp(tester);
        expect(h.session.pttModeCalls, contains(true));
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);

        h.voice.setPushToTalkPressed(true);
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);
        expect(h.session.pttPressedCalls, [true]);

        h.voice.setPushToTalkPressed(false);
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);
        expect(h.session.pttPressedCalls, [true]);

        await tester.pump(const Duration(milliseconds: 150));
        expect(
          h.container.read(voiceControllerProvider).pushToTalkActive,
          isTrue,
          reason: 'mic stays open through the release delay tail',
        );

        await tester.pump(const Duration(milliseconds: 60));
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
        expect(h.session.pttPressedCalls, [true, false]);
      },
    );

    testWidgets('re-pressing before release delay cancels the pending close', (
      tester,
    ) async {
      final h = await _pumpVoiceApp(tester);

      h.voice.setPushToTalkPressed(true);
      h.voice.setPushToTalkPressed(false);
      await tester.pump(const Duration(milliseconds: 100));

      // Re-press before the 200 ms tail elapses.
      h.voice.setPushToTalkPressed(true);
      await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 50));
      expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);
      expect(h.session.pttPressedCalls, isNot(contains(false)));

      // Clean release.
      h.voice.setPushToTalkPressed(false);
      await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 20));
      expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
      expect(h.session.pttPressedCalls.last, isFalse);
    });

    testWidgets(
      'self-mute blocks push-to-talk and muting mid-hold closes immediately',
      (tester) async {
        final h = await _pumpVoiceApp(tester);

        h.voice.setPushToTalkPressed(true);
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

        h.voice.setMute(true);
        await tester.pump();
        expect(h.container.read(voiceControllerProvider).selfMute, isTrue);
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
        expect(h.session.pttPressedCalls.last, isFalse);

        // Pressing while self-muted must not open transmission.
        final callsBefore = h.session.pttPressedCalls.length;
        h.voice.setPushToTalkPressed(true);
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
        expect(
          h.session.pttPressedCalls.skip(callsBefore),
          isNot(contains(true)),
        );
        h.voice.setPushToTalkPressed(false);
      },
    );

    testWidgets('disabling push-to-talk mid-hold cancels timer and notifies session', (
      tester,
    ) async {
      final h = await _pumpVoiceApp(tester);

      h.voice.setPushToTalkPressed(true);
      h.voice.setPushToTalkPressed(false);
      expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

      h.settings.setPushToTalk(false);
      await tester.pump();
      expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
      expect(h.session.pttModeCalls.last, isFalse);

      // Advance past the old delay — no stale timer should fire.
      final callsBefore = h.session.pttPressedCalls.length;
      await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 50));
      expect(h.session.pttPressedCalls.length, callsBefore);
    });

    testWidgets('leaving voice cancels any pending release timer cleanly', (
      tester,
    ) async {
      final h = await _pumpVoiceApp(tester);

      h.voice.setPushToTalkPressed(true);
      h.voice.setPushToTalkPressed(false);
      await h.voice.leave();
      await tester.pump();

      expect(h.container.read(voiceControllerProvider).isConnected, isFalse);
      expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);

      final callsBefore = h.session.pttPressedCalls.length;
      await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 50));
      expect(h.session.pttPressedCalls.length, callsBefore);
    });
  });

  group('keyboard push-to-talk and text-input focus', () {
    testWidgets(
      'bound key toggles PTT, ignores repeats and ignores unbound keys',
      (tester) async {
        final h = await _pumpVoiceApp(tester);

        // Unbound key does nothing.
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.keyA,
          physicalKey: PhysicalKeyboardKey.keyA,
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.keyA,
          physicalKey: PhysicalKeyboardKey.keyA,
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);

        // Default bound key: backquote.
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
          character: '`',
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

        // Repeat events keep transmitting without resetting.
        await tester.sendKeyRepeatEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
          character: '`',
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

        // Release closes after pushToTalkReleaseDelay.
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);
        await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 20));
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
      },
    );

    testWidgets('suppresses printable PTT key while typing in a TextField', (
      tester,
    ) async {
      final h = await _pumpVoiceApp(
        tester,
        child: const TextField(key: Key('chat-input')),
      );

      await tester.tap(find.byKey(const Key('chat-input')));
      await tester.pump();

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.backquote,
        physicalKey: PhysicalKeyboardKey.backquote,
        character: '`',
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.backquote,
        physicalKey: PhysicalKeyboardKey.backquote,
      );
      await tester.pump();

      expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
      expect(h.session.pttPressedCalls, isEmpty);
    });

    testWidgets(
      'allows function and modifier PTT keys while typing in a TextField',
      (tester) async {
        final h = await _pumpVoiceApp(
          tester,
          initialSettings: AccordSettings(
            pushToTalk: true,
            pushToTalkKey: PhysicalKeyboardKey.f9.usbHidUsage,
            pushToTalkKeyLabel: 'F9',
            voiceAfkTimeoutMinutes: 0,
          ),
          child: const TextField(key: Key('chat-input')),
        );

        await tester.tap(find.byKey(const Key('chat-input')));
        await tester.pump();

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.f9,
          physicalKey: PhysicalKeyboardKey.f9,
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.f9,
          physicalKey: PhysicalKeyboardKey.f9,
        );
        await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 20));
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);

        // Also works for a dedicated modifier key (Right Control).
        h.settings.setPushToTalkKey(
          PhysicalKeyboardKey.controlRight.usbHidUsage,
          'Control Right',
        );
        await tester.pump();

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.controlRight,
          physicalKey: PhysicalKeyboardKey.controlRight,
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.controlRight,
          physicalKey: PhysicalKeyboardKey.controlRight,
        );
        await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 20));
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
      },
    );

    testWidgets(
      'releasing a held PTT key still closes transmission after focus moves into a TextField',
      (tester) async {
        final h = await _pumpVoiceApp(
          tester,
          child: const TextField(key: Key('chat-input')),
        );

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
          character: '`',
        );
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isTrue);

        // Focus shifts into a text field while the PTT key is still held.
        await tester.tap(find.byKey(const Key('chat-input')));
        await tester.pump();

        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.backquote,
          physicalKey: PhysicalKeyboardKey.backquote,
        );
        await tester.pump(pushToTalkReleaseDelay + const Duration(milliseconds: 20));
        expect(h.container.read(voiceControllerProvider).pushToTalkActive, isFalse);
      },
    );
  });

  group('PushToTalkButton widget', () {
    testWidgets('reports press on pointer down and release on up or cancel', (
      tester,
    ) async {
      final changes = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Center(
              child: PushToTalkButton(
                key: const Key('ptt-btn'),
                active: false,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byKey(const Key('ptt-btn')));

      // Press and release.
      final g1 = await tester.startGesture(center);
      await tester.pump();
      expect(changes, [true]);
      expect(find.text('Talking'), findsOneWidget);

      await g1.up();
      await tester.pump();
      expect(changes, [true, false]);
      expect(find.text('Hold to talk'), findsOneWidget);

      // Press and cancel.
      final g2 = await tester.startGesture(center);
      await tester.pump();
      expect(changes, [true, false, true]);

      await g2.cancel();
      await tester.pump();
      expect(changes, [true, false, true, false]);
    });

    testWidgets('stays pressed across multi-touch until the last pointer lifts', (
      tester,
    ) async {
      final changes = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Center(
              child: PushToTalkButton(
                key: const Key('ptt-btn'),
                active: false,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byKey(const Key('ptt-btn')));
      final finger1 = await tester.startGesture(center, pointer: 1);
      await tester.pump();
      final finger2 = await tester.startGesture(center, pointer: 2);
      await tester.pump();
      expect(changes, [true]);

      await finger2.up();
      await tester.pump();
      expect(changes, [true], reason: 'finger 1 is still holding');

      await finger1.up();
      await tester.pump();
      expect(changes, [true, false]);
    });

    testWidgets('releases cleanly if disposed while held', (tester) async {
      final changes = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Center(
              child: PushToTalkButton(
                key: const Key('ptt-btn'),
                active: false,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byKey(const Key('ptt-btn')));
      final gesture = await tester.startGesture(center);
      await tester.pump();
      expect(changes, [true]);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(changes, [true, false]);
      await gesture.up();
    });

    testWidgets('compact button fits narrow 180px sidebar with long key label', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: SizedBox(
              width: AccordSettings.minChannelListWidth,
              child: PushToTalkButton(
                compact: true,
                active: false,
                keyLabel: 'Control Right',
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('VoiceBar and VoiceChannelView hold-to-talk integration', () {
    testWidgets(
      'VoiceBar shows hold-to-talk only when enabled and unmuted',
      (tester) async {
        final voice = _RecordingVoiceController(
          const VoiceConnection(channelId: 'c1', selfMute: false),
        );
        final container = ProviderContainer(
          overrides: [
            voiceControllerProvider.overrideWith(() => voice),
            settingsControllerProvider.overrideWith(
              () => _MemorySettingsController(
                const AccordSettings(pushToTalk: false),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(body: SizedBox(width: 300, child: VoiceBar())),
            ),
          ),
        );
        await tester.pump();

        // Disabled → button absent.
        expect(find.byKey(const Key('push-to-talk-button')), findsNothing);

        // Enabled and unmuted → button present with no overflow.
        container.read(settingsControllerProvider.notifier).setPushToTalk(true);
        await tester.pump();
        expect(tester.takeException(), isNull);
        final button = find.byKey(const Key('push-to-talk-button'));
        expect(button, findsOneWidget);

        final gesture = await tester.startGesture(tester.getCenter(button));
        await tester.pump();
        expect(voice.pttPresses, [true]);

        await gesture.up();
        await tester.pump();
        expect(voice.pttPresses, [true, false]);

        // Self-muted → button hidden.
        container.read(voiceControllerProvider.notifier).setMute(true);
        await tester.pump();
        expect(find.byKey(const Key('push-to-talk-button')), findsNothing);
      },
    );

    testWidgets(
      'VoiceChannelView control bar exposes hold-to-talk on narrow mobile widths',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final voice = _RecordingVoiceController(
          const VoiceConnection(channelId: 'c1', selfMute: false),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              voiceControllerProvider.overrideWith(() => voice),
              settingsControllerProvider.overrideWith(
                () => _MemorySettingsController(
                  const AccordSettings(pushToTalk: true),
                ),
              ),
              connectionsControllerProvider.overrideWith(
                _ActiveConnections.new,
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(
                body: VoiceChannelView(
                  channelId: 'c1',
                  spaceId: null,
                  channelName: 'Call',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final button = find.byKey(const Key('voice-view-push-to-talk-button'));
        expect(button, findsOneWidget);

        final gesture = await tester.startGesture(tester.getCenter(button));
        await tester.pump();
        expect(voice.pttPresses, [true]);

        await gesture.up();
        await tester.pump();
        expect(voice.pttPresses, [true, false]);
      },
    );
  });
}
