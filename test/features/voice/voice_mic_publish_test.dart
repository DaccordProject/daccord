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
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A [VoiceSession] stand-in that never touches LiveKit: `connect` just
/// records the call and reports whatever mic outcome the test configured, and
/// `setMicEnabled` answers an unmute with [unmuteError].
class _FakeSession extends VoiceSession {
  String? micErrorOnConnect;
  String? connectionError;
  String? unmuteError;
  int connects = 0;
  bool? connectedMuted;
  bool? connectedRelayOnly;
  String? connectedInputDeviceId;
  String? connectedOutputDeviceId;
  int? connectedInputVolume;
  int? connectedOutputVolume;
  Map<String, int>? connectedUserVolumes;
  VoiceAudioOptions? connectedAudio;
  final updatedUserVolumes = <Map<String, int>>[];
  final micToggles = <bool>[];
  final audioOptionUpdates = <VoiceAudioOptions>[];

  @override
  String? get micError => micErrorOnConnect;

  @override
  String? get lastError => connectionError;

  @override
  Future<void> connect(
    String url,
    String token, {
    bool selfMute = false,
    bool selfDeaf = false,
    String? audioInputDeviceId,
    String? audioOutputDeviceId,
    int outputVolume = 100,
    int inputVolume = 100,
    bool relayOnly = false,
    Map<String, int>? userVolumes,
    VoiceAudioOptions? audio,
  }) async {
    connects++;
    connectedMuted = selfMute;
    connectedRelayOnly = relayOnly;
    connectedInputDeviceId = audioInputDeviceId;
    connectedOutputDeviceId = audioOutputDeviceId;
    connectedInputVolume = inputVolume;
    connectedOutputVolume = outputVolume;
    connectedUserVolumes = userVolumes;
    connectedAudio = audio;
  }

  @override
  Future<void> setUserVolumes(Map<String, int> userVolumes) async {
    updatedUserVolumes.add(userVolumes);
  }

  @override
  Future<void> setAudioOptions(VoiceAudioOptions audio) async {
    audioOptionUpdates.add(audio);
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<String?> setMicEnabled(bool enabled) async {
    micToggles.add(enabled);
    return enabled ? unmuteError : null;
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

class _FixedSettingsController extends SettingsController {
  _FixedSettingsController({AccordSettings? initial, bool relayOnly = false})
    : _initial = initial ?? AccordSettings(voiceRelayOnly: relayOnly);
  final AccordSettings _initial;

  @override
  AccordSettings build() => _initial;

  void emitForTest(AccordSettings next) => state = next;

  @override
  void setVoiceNoiseSuppression(bool enabled) =>
      state = state.copyWith(voiceNoiseSuppression: enabled);

  @override
  void setVoiceEchoCancellation(bool enabled) =>
      state = state.copyWith(voiceEchoCancellation: enabled);

  @override
  void setVoiceAutoGainControl(bool enabled) =>
      state = state.copyWith(voiceAutoGainControl: enabled);

  @override
  void setVoiceHighQualityAudio(bool enabled) =>
      state = state.copyWith(voiceHighQualityAudio: enabled);
}

/// A [VoiceController] already sitting muted in a channel, for the unmute
/// cases.
class _MutedInCallVoiceController extends VoiceController {
  _MutedInCallVoiceController({this.error});
  final String? error;
  @override
  VoiceConnection build() => VoiceConnection(
    channelId: 'c1',
    spaceId: 's1',
    serverKey: 'server-key',
    selfMute: true,
    error: error,
  );
}

/// Serves the REST voice join with LiveKit credentials and an empty list for
/// everything else (voice status, leave).
AccordClient _client() {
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

({ProviderContainer container, _FakeSession session}) _harness({
  VoiceController Function()? voice,
  bool relayOnly = false,
  AccordSettings? settings,
}) {
  final client = _client();
  addTearDown(client.dispose);
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWith(() => _FakeAccordAuth(client)),
      connectionsControllerProvider.overrideWith(_ActiveConnections.new),
      settingsControllerProvider.overrideWith(
        () => _FixedSettingsController(initial: settings, relayOnly: relayOnly),
      ),
      if (voice != null) voiceControllerProvider.overrideWith(voice),
    ],
  );
  addTearDown(container.dispose);
  final session = _FakeSession();
  container.read(voiceControllerProvider.notifier).debugSession = session;
  return (container: container, session: session);
}

Future<void> pump() => Future<void>.delayed(Duration.zero);

void main() {
  // join() arms the AFK monitor, which installs input hooks on the binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => soundManager.voiceSessionActive = false);

  test(
    'relay-only preference reaches initial join and gateway reconnect',
    () async {
      final h = _harness(relayOnly: true);
      final controller = h.container.read(voiceControllerProvider.notifier);
      await controller.join('c1', 's1');
      expect(h.session.connectedRelayOnly, isTrue);
      controller.handleServerUpdate(
        AccordVoiceServerUpdate.fromJson({
          'channel_id': 'c1',
          'livekit_url': 'wss://livekit.example',
          'token': 'refreshed',
        }),
      );
      await pump();
      expect(h.session.connects, 2);
      expect(h.session.connectedRelayOnly, isTrue);
    },
  );

  test(
    'per-user and per-stream volumes reach initial join, SFU reconnect, and live updates',
    () async {
      final aliceKey = const ServerEntityKey('server-key', 'alice').encoded;
      final streamKey = ServerEntityKey(
        'server-key',
        streamVolumeId('alice'),
      ).encoded;
      final bobKey = const ServerEntityKey('server-key', 'bob').encoded;
      final initial = AccordSettings(
        outputVolume: 85,
        userVolumes: {aliceKey: 140, streamKey: 60},
        locallyMutedUsers: [bobKey],
      );
      final h = _harness(settings: initial);
      final controller = h.container.read(voiceControllerProvider.notifier);

      await controller.join('c1', 's1');
      expect(h.session.connectedOutputVolume, 85);
      expect(h.session.connectedUserVolumes, {
        'alice': 140,
        streamVolumeId('alice'): 60,
        'bob': 0,
      });

      // SFU-move server_update preserves volumes and devices.
      controller.handleServerUpdate(
        AccordVoiceServerUpdate.fromJson({
          'channel_id': 'c1',
          'livekit_url': 'wss://livekit.example',
          'token': 'moved',
        }),
      );
      await pump();
      expect(h.session.connects, 2);
      expect(h.session.connectedOutputVolume, 85);
      expect(h.session.connectedUserVolumes, {
        'alice': 140,
        streamVolumeId('alice'): 60,
        'bob': 0,
      });

      // Live volume update reaches the active session without reconnecting.
      final settingsCtrl =
          h.container.read(settingsControllerProvider.notifier)
              as _FixedSettingsController;
      settingsCtrl.emitForTest(
        initial.copyWith(
          userVolumes: {aliceKey: 75, streamKey: 30},
          locallyMutedUsers: const [],
        ),
      );
      expect(h.session.updatedUserVolumes, [
        {'alice': 75, streamVolumeId('alice'): 30},
      ]);
    },
  );

  group('initial mic publish (#325)', () {
    test(
      'a failed media connection reports failure and can retry the same channel',
      () async {
        final h = _harness();
        final voice = h.container.read(voiceControllerProvider.notifier);
        h.session.connectionError = 'Timed out waiting for PeerConnection';

        await voice.join('c1', 's1');
        expect(
          h.container.read(voiceControllerProvider).sessionState,
          VoiceSessionState.failed,
        );
        expect(
          h.container.read(voiceControllerProvider).error,
          h.session.connectionError,
        );
        expect(soundManager.voiceSessionActive, isFalse);

        h.session.connectionError = null;
        await voice.join('c1', 's1');
        expect(h.session.connects, 2);
        expect(h.container.read(voiceControllerProvider).error, isNull);
        expect(soundManager.voiceSessionActive, isTrue);
      },
    );

    test('a denied microphone joins muted with the reason surfaced', () async {
      final h = _harness();
      h.session.micErrorOnConnect = micPermissionDeniedMessage;

      await h.container.read(voiceControllerProvider.notifier).join('c1', 's1');

      final state = h.container.read(voiceControllerProvider);
      expect(h.session.connects, 1);
      expect(
        h.session.connectedMuted,
        isFalse,
        reason: 'the mic was asked for',
      );
      expect(state.isConnected, isTrue, reason: 'still in the channel');
      expect(state.selfMute, isTrue, reason: 'no live mic, so shown muted');
      expect(state.error, micPermissionDeniedMessage);
    });

    test('a published microphone joins live with no error', () async {
      final h = _harness();

      await h.container.read(voiceControllerProvider.notifier).join('c1', 's1');

      final state = h.container.read(voiceControllerProvider);
      expect(state.isConnected, isTrue);
      expect(state.selfMute, isFalse);
      expect(state.error, isNull);
    });
  });

  group('unmute', () {
    test('a successful microphone retry clears the capture failure', () async {
      final h = _harness(
        voice: () => _MutedInCallVoiceController(
          error: 'Microphone unavailable: capture failed',
        ),
      );
      h.container.read(voiceControllerProvider.notifier).setMute(false);
      await pump();
      expect(h.container.read(voiceControllerProvider).selfMute, isFalse);
      expect(h.container.read(voiceControllerProvider).error, isNull);
    });

    test(
      'an unmute the platform refuses reverts to muted and says why',
      () async {
        final h = _harness(voice: _MutedInCallVoiceController.new);
        h.session.unmuteError = 'Microphone unavailable: NotFoundError';

        h.container.read(voiceControllerProvider.notifier).setMute(false);
        await pump();

        final state = h.container.read(voiceControllerProvider);
        expect(h.session.micToggles, [true]);
        expect(state.selfMute, isTrue);
        expect(state.error, 'Microphone unavailable: NotFoundError');
      },
    );

    test('a successful unmute goes live', () async {
      final h = _harness(voice: _MutedInCallVoiceController.new);

      h.container.read(voiceControllerProvider.notifier).setMute(false);
      await pump();

      final state = h.container.read(voiceControllerProvider);
      expect(h.session.micToggles, [true]);
      expect(state.selfMute, isFalse);
      expect(state.error, isNull);
    });
  });

  group('sound manager call tracking (#323)', () {
    test('the live-session flag wraps join and leave', () async {
      final h = _harness();
      final voice = h.container.read(voiceControllerProvider.notifier);
      expect(soundManager.voiceSessionActive, isFalse);

      await voice.join('c1', 's1');
      expect(soundManager.voiceSessionActive, isTrue);

      await voice.leave();
      expect(soundManager.voiceSessionActive, isFalse);
      expect(h.container.read(voiceControllerProvider).isConnected, isFalse);
    });
  });

  group('audio processing & quality options (#480)', () {
    test(
      'audio options, devices, and volumes reach initial join and SFU-move reconnect',
      () async {
        const customSettings = AccordSettings(
          audioInputDeviceId: 'mic-usb',
          audioOutputDeviceId: 'headphones-1',
          inputVolume: 130,
          outputVolume: 85,
          voiceNoiseSuppression: false,
          voiceEchoCancellation: true,
          voiceAutoGainControl: false,
          voiceHighQualityAudio: true,
        );
        final h = _harness(settings: customSettings);
        final voice = h.container.read(voiceControllerProvider.notifier);

        await voice.join('c1', 's1');
        expect(h.session.connectedAudio, voiceAudioOptionsOf(customSettings));
        expect(h.session.connectedInputDeviceId, 'mic-usb');
        expect(h.session.connectedOutputDeviceId, 'headphones-1');
        expect(h.session.connectedInputVolume, 130);
        expect(h.session.connectedOutputVolume, 85);

        voice.handleServerUpdate(
          AccordVoiceServerUpdate.fromJson({
            'channel_id': 'c1',
            'livekit_url': 'wss://livekit.example',
            'token': 'moved-sfu',
          }),
        );
        await pump();
        expect(h.session.connects, 2);
        expect(h.session.connectedAudio, voiceAudioOptionsOf(customSettings));
        expect(h.session.connectedInputDeviceId, 'mic-usb');
        expect(h.session.connectedOutputDeviceId, 'headphones-1');
        expect(h.session.connectedInputVolume, 130);
        expect(h.session.connectedOutputVolume, 85);
      },
    );

    test('mid-call setting toggles forward live audio options to the session', () async {
      final h = _harness();
      final voice = h.container.read(voiceControllerProvider.notifier);
      final settings = h.container.read(settingsControllerProvider.notifier);

      // Toggles before joining do not push to the session.
      settings.setVoiceNoiseSuppression(false);
      expect(h.session.audioOptionUpdates, isEmpty);

      await voice.join('c1', 's1');
      expect(
        h.session.connectedAudio,
        const VoiceAudioOptions(noiseSuppression: false),
      );

      settings.setVoiceEchoCancellation(false);
      settings.setVoiceAutoGainControl(false);
      settings.setVoiceHighQualityAudio(true);

      expect(h.session.audioOptionUpdates, [
        const VoiceAudioOptions(
          noiseSuppression: false,
          echoCancellation: false,
        ),
        const VoiceAudioOptions(
          noiseSuppression: false,
          echoCancellation: false,
          autoGainControl: false,
        ),
        const VoiceAudioOptions(
          noiseSuppression: false,
          echoCancellation: false,
          autoGainControl: false,
          highQuality: true,
        ),
      ]);
    });
  });
}
