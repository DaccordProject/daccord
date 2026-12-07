import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/services/mobile_call_bridge.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSession extends VoiceSession {
  _FakeSession({super.mobileBridge});

  final micToggles = <bool>[];
  int disconnects = 0;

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
  }) async {}

  @override
  Future<void> disconnect() async {
    disconnects++;
  }

  @override
  Future<String?> setMicEnabled(bool enabled) async {
    micToggles.add(enabled);
    return null;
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

class _FixedSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _SeededChannels extends AccordChannelsController {
  _SeededChannels(this._channels);
  final List<AccordChannel> _channels;

  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => _channels;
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

Future<void> _pump() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(MobileCallBridge.channelName);
  late List<MethodCall> recordedCalls;
  late bool startScreenCaptureResult;

  setUp(() {
    recordedCalls = <MethodCall>[];
    startScreenCaptureResult = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          recordedCalls.add(call);
          if (call.method == 'startScreenCapture') {
            return startScreenCaptureResult;
          }
          return null;
        });
  });

  tearDown(() {
    soundManager.voiceSessionActive = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('MobileCallBridge platform gating', () {
    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.windows,
      TargetPlatform.macOS,
    ]) {
      test('is a clean no-op on ${platform.name}', () async {
        final bridge = MobileCallBridge(
          channel: channel,
          platformOverride: platform,
          isWebOverride: false,
          requestAndroidCapturePermission: () async =>
              fail('desktop must never request Android MediaProjection'),
          readDisplayLongSide: () => 2560,
        );

        expect(bridge.isMobile, isFalse);
        expect(bridge.androidCaptureLongSide, isNull);

        bridge.attach();
        expect(bridge.isAttached, isFalse);

        await bridge.startCall(channelName: 'General', muted: false);
        await bridge.updateCall(muted: true);
        await bridge.stopCall();
        expect(await bridge.prepareScreenCapture(), isTrue);
        await bridge.releaseScreenCapture();
        bridge.detach();

        expect(recordedCalls, isEmpty);
      });
    }

    test('is a clean no-op on Web', () async {
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.android,
        isWebOverride: true,
        requestAndroidCapturePermission: () async =>
            fail('web must never request Android MediaProjection'),
        readDisplayLongSide: () => 2560,
      );

      expect(bridge.isMobile, isFalse);
      expect(bridge.androidCaptureLongSide, isNull);
      await bridge.startCall(channelName: 'General', muted: false);
      expect(await bridge.prepareScreenCapture(), isTrue);
      await bridge.releaseScreenCapture();
      expect(recordedCalls, isEmpty);
    });
  });

  group('MobileCallBridge Android 14+ screen capture', () {
    test('requests MediaProjection consent before starting foreground service', () async {
      final events = <String>[];
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.android,
        isWebOverride: false,
        requestAndroidCapturePermission: () async {
          events.add('consent');
          return true;
        },
        readDisplayLongSide: () => 3200,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            events.add(call.method);
            recordedCalls.add(call);
            return call.method == 'startScreenCapture' ? true : null;
          });

      expect(bridge.androidCaptureLongSide, 3200);
      expect(await bridge.prepareScreenCapture(), isTrue);
      expect(bridge.isScreenCaptureActive, isTrue);
      expect(events, ['consent', 'startScreenCapture']);

      await bridge.releaseScreenCapture();
      expect(bridge.isScreenCaptureActive, isFalse);
      expect(events, ['consent', 'startScreenCapture', 'stopScreenCapture']);

      // Releasing twice is idempotent.
      await bridge.releaseScreenCapture();
      expect(recordedCalls.map((c) => c.method).toList(), [
        'startScreenCapture',
        'stopScreenCapture',
      ]);
    });

    test('cancelled consent does not start the foreground service', () async {
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.android,
        isWebOverride: false,
        requestAndroidCapturePermission: () async => false,
      );

      expect(await bridge.prepareScreenCapture(), isFalse);
      expect(bridge.isScreenCaptureActive, isFalse);
      expect(recordedCalls, isEmpty);
    });

    test('foreground service rejection returns false without marking active', () async {
      startScreenCaptureResult = false;
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.android,
        isWebOverride: false,
        requestAndroidCapturePermission: () async => true,
      );

      expect(await bridge.prepareScreenCapture(), isFalse);
      expect(bridge.isScreenCaptureActive, isFalse);
    });
  });

  group('MobileCallBridge iOS screen capture & call controls', () {
    test('prepareScreenCapture passes through and releaseScreenCapture signals stop', () async {
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
        isWebOverride: false,
        requestAndroidCapturePermission: () async =>
            fail('iOS uses ReplayKit, not Android MediaProjection'),
        readDisplayLongSide: () => 2532,
      );

      expect(bridge.isIOS, isTrue);
      expect(bridge.androidCaptureLongSide, isNull);
      expect(await bridge.prepareScreenCapture(), isTrue);
      expect(recordedCalls, isEmpty);

      await bridge.releaseScreenCapture();
      expect(recordedCalls.map((c) => c.method).toList(), ['stopScreenCapture']);
    });

    test('deduplicates updateCall and clears state on stopCall', () async {
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.iOS,
        isWebOverride: false,
      );

      await bridge.startCall(channelName: 'Lounge', muted: false);
      await bridge.updateCall(muted: false); // identical -> skipped
      await bridge.updateCall(muted: true);
      await bridge.stopCall();
      await bridge.stopCall(); // already stopped -> skipped

      expect(recordedCalls.map((c) => c.method).toList(), [
        'startCall',
        'updateCall',
        'stopCall',
      ]);
      expect(recordedCalls[0].arguments, {'channelName': 'Lounge', 'muted': false});
      expect(recordedCalls[1].arguments, {'channelName': 'Lounge', 'muted': true});
      bridge.detach();
    });
  });

  group('VoiceController integration with MobileCallBridge', () {
    test('join, native mute/unmute, disconnect, and dispose lifecycle', () async {
      final client = _voiceClient();
      addTearDown(client.dispose);
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.android,
        isWebOverride: false,
      );
      final session = _FakeSession(mobileBridge: bridge);

      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(() => _FakeAccordAuth(client)),
          connectionsControllerProvider.overrideWith(_ActiveConnections.new),
          settingsControllerProvider.overrideWith(_FixedSettings.new),
          accordChannelsControllerProvider('server-key', 's1').overrideWith(
            () => _SeededChannels([
              AccordChannel(id: 'c1', type: 'voice', name: 'Gaming'),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Ensure the seeded channel provider is alive so _resolveCallLabel sees it.
      container.read(accordChannelsControllerProvider('server-key', 's1'));

      final notifier = container.read(voiceControllerProvider.notifier);
      notifier.debugMobileCallBridge = bridge;
      notifier.debugSession = session;

      await notifier.join('c1', 's1');
      await _pump();

      expect(recordedCalls.length, 1);
      expect(recordedCalls.first.method, 'startCall');
      expect(recordedCalls.first.arguments, {
        'channelName': 'Gaming',
        'muted': false,
      });

      // Native notification "Mute" button (toggleMute).
      await bridge.handleMethodCall(const MethodCall('toggleMute'));
      await _pump();
      expect(container.read(voiceControllerProvider).selfMute, isTrue);
      expect(recordedCalls.last.method, 'updateCall');
      expect(recordedCalls.last.arguments, {
        'channelName': 'Gaming',
        'muted': true,
      });

      // iOS CallKit explicit unmute (setMute).
      await bridge.handleMethodCall(
        const MethodCall('setMute', {'muted': false}),
      );
      await _pump();
      expect(container.read(voiceControllerProvider).selfMute, isFalse);
      expect(recordedCalls.last.method, 'updateCall');
      expect(recordedCalls.last.arguments, {
        'channelName': 'Gaming',
        'muted': false,
      });

      // Native "Disconnect" action tears down the call and stops the service.
      await bridge.handleMethodCall(const MethodCall('disconnect'));
      await _pump();
      expect(container.read(voiceControllerProvider).isConnected, isFalse);
      expect(session.disconnects, 1);
      expect(recordedCalls.last.method, 'stopCall');
    });

    test('dispose stops an active mobile call and detaches the channel', () async {
      final client = _voiceClient();
      addTearDown(client.dispose);
      final bridge = MobileCallBridge(
        channel: channel,
        platformOverride: TargetPlatform.android,
        isWebOverride: false,
      );
      final session = _FakeSession(mobileBridge: bridge);

      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWith(() => _FakeAccordAuth(client)),
          connectionsControllerProvider.overrideWith(_ActiveConnections.new),
          settingsControllerProvider.overrideWith(_FixedSettings.new),
        ],
      );

      final notifier = container.read(voiceControllerProvider.notifier);
      notifier.debugMobileCallBridge = bridge;
      notifier.debugSession = session;

      await notifier.join('c1', 's1');
      await _pump();
      expect(bridge.isCallActive, isTrue);
      expect(bridge.isAttached, isTrue);

      container.dispose();
      await _pump();

      expect(bridge.isCallActive, isFalse);
      expect(bridge.isAttached, isFalse);
      expect(recordedCalls.map((c) => c.method), contains('stopCall'));
    });
  });
}
