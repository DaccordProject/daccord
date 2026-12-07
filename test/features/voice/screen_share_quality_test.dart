import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart'
    show AudioEncoding, VideoDimensions;

/// Captures the arguments the controller hands the LiveKit session, so the
/// screen-share quality path can be asserted without a native room.
class _RecordingSession extends VoiceSession {
  bool? enabled;
  int? width;
  int? height;
  int? fps;
  int? bitrate;
  bool? motionPriority;
  bool? withAudio;
  int calls = 0;

  // Camera capture, recorded separately so a test can prove the two toggles
  // read different settings.
  int? cameraWidth;
  int? cameraHeight;
  int? cameraFps;
  int? cameraBitrate;

  /// What the next start reports: false simulates a cancelled picker.
  bool startSucceeds = true;

  @override
  Future<bool> setScreenShareEnabled(
    bool enabled, {
    String? sourceId,
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    bool motionPriority = true,
    bool withAudio = false,
  }) async {
    calls++;
    if (enabled && !startSucceeds) return false;
    this.enabled = enabled;
    this.width = width;
    this.height = height;
    this.fps = fps;
    this.bitrate = bitrate;
    this.motionPriority = motionPriority;
    this.withAudio = withAudio;
    return true;
  }

  @override
  Future<void> setCameraEnabled(
    bool enabled, {
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    String? deviceId,
  }) async {
    cameraWidth = width;
    cameraHeight = height;
    cameraFps = fps;
    cameraBitrate = bitrate;
  }
}

/// A [VoiceController] that starts out "connected" (so the media toggles run)
/// without ever touching LiveKit or the gateway.
class _ConnectedVoiceController extends VoiceController {
  @override
  VoiceConnection build() => const VoiceConnection(channelId: 'c1');
}

class _FixedSettingsController extends SettingsController {
  _FixedSettingsController(this._settings);
  final AccordSettings _settings;
  @override
  AccordSettings build() => _settings;
}

({ProviderContainer container, _RecordingSession session}) _harness(
  AccordSettings settings,
) {
  final container = ProviderContainer(
    overrides: [
      settingsControllerProvider.overrideWith(
        () => _FixedSettingsController(settings),
      ),
      voiceControllerProvider.overrideWith(_ConnectedVoiceController.new),
    ],
  );
  addTearDown(container.dispose);
  final session = _RecordingSession();
  container.read(voiceControllerProvider.notifier).debugSession = session;
  return (container: container, session: session);
}

void main() {
  group('toggleScreenShare state', () {
    test('a cancelled picker leaves nothing shared', () async {
      final h = _harness(const AccordSettings());
      h.session.startSucceeds = false;

      await h.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();

      // The bar used to light up its "sharing" button and the grid grew a
      // phantom tile after dismissing the browser's share prompt.
      expect(h.container.read(voiceControllerProvider).selfStream, isFalse);
      expect(h.session.enabled, isNull);
    });

    test('a started share is reflected, and stopping clears it', () async {
      final h = _harness(const AccordSettings());
      final notifier = h.container.read(voiceControllerProvider.notifier);

      await notifier.toggleScreenShare();
      expect(h.container.read(voiceControllerProvider).selfStream, isTrue);

      await notifier.toggleScreenShare();
      expect(h.container.read(voiceControllerProvider).selfStream, isFalse);
      expect(h.session.enabled, isFalse);
    });
  });

  group('toggleScreenShare quality', () {
    tearDown(() => debugCanShareScreenAudio = null);

    test('passes the screen-share settings, not the camera ones', () async {
      // Camera deliberately set to something different from screen share, so a
      // regression that reads `videoDimensions`/`videoFps`/`videoBitrate`
      // again fails here.
      const settings = AccordSettings(
        videoResolution: 0, // 854x480 camera
        videoFps: 15,
        screenShareResolution: 2, // 1920x1080 share
        screenShareFps: 60,
      );
      final h = _harness(settings);

      await h.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();

      expect(h.session.enabled, isTrue);
      expect(h.session.width, 1920);
      expect(h.session.height, 1080);
      expect(h.session.fps, 60);
      expect(h.session.bitrate, settings.screenShareBitrate);
      expect(h.session.motionPriority, isTrue);

      // The camera values it used to send.
      expect(h.session.width, isNot(854));
      expect(h.session.fps, isNot(settings.videoFps));
      expect(h.session.bitrate, isNot(settings.videoBitrate));
    });

    test('shares audio only when supported by the platform and enabled', () async {
      debugCanShareScreenAudio = true;
      final onWebDefault = _harness(const AccordSettings());
      await onWebDefault.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();
      expect(onWebDefault.session.withAudio, isTrue);

      final onWebOff = _harness(const AccordSettings(screenShareAudio: false));
      await onWebOff.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();
      expect(onWebOff.session.withAudio, isFalse);

      debugCanShareScreenAudio = false;
      final onNative = _harness(const AccordSettings(screenShareAudio: true));
      await onNative.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();
      expect(onNative.session.withAudio, isFalse);
    });

    test('the default install shares at 720p60, not 720p30', () async {
      final h = _harness(const AccordSettings());

      await h.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();

      expect(h.session.width, 1280);
      expect(h.session.height, 720);
      expect(h.session.fps, 60);
      expect(h.session.bitrate, 3000000);
    });

    test('the motion-priority preference is forwarded', () async {
      final h = _harness(
        const AccordSettings(screenShareMotionPriority: false),
      );

      await h.container
          .read(voiceControllerProvider.notifier)
          .toggleScreenShare();

      expect(h.session.motionPriority, isFalse);
    });

    test('toggling again stops the share', () async {
      final h = _harness(const AccordSettings());
      final notifier = h.container.read(voiceControllerProvider.notifier);

      await notifier.toggleScreenShare();
      expect(h.container.read(voiceControllerProvider).selfStream, isTrue);

      await notifier.toggleScreenShare();
      expect(h.session.enabled, isFalse);
      expect(h.session.calls, 2);
      expect(h.container.read(voiceControllerProvider).selfStream, isFalse);
    });

    test('the camera toggle still uses the camera settings', () async {
      const settings = AccordSettings(
        videoResolution: 2, // 1920x1080 camera
        videoFps: 30,
        screenShareResolution: 0,
        screenShareFps: 60,
      );
      final h = _harness(settings);

      await h.container.read(voiceControllerProvider.notifier).toggleVideo();

      expect(h.session.cameraWidth, 1920);
      expect(h.session.cameraHeight, 1080);
      expect(h.session.cameraFps, 30);
      expect(h.session.cameraBitrate, settings.videoBitrate);
    });
  });

  group('screen-share fallbacks', () {
    test('an unspecified frame rate means 60, never LiveKit\'s 15 fps '
        'slideshow preset', () {
      expect(defaultScreenShareFps, 60);
      expect(defaultScreenShareFps, AccordSettings.defaultScreenShareFps);
    });

    test('the fallback bitrate matches the 720p60 setting', () {
      expect(
        defaultScreenShareBitrate,
        const AccordSettings().screenShareBitrate,
      );
    });
  });

  group('buildScreenShareCaptureConfig', () {
    test('maps every 480p-4K x FPS preset to matching capture & encoding params', () {
      final expectedDimensions = <int, (int, int)>{
        0: (854, 480),
        1: (1280, 720),
        2: (1920, 1080),
        3: (2560, 1440),
        4: (3840, 2160),
      };

      for (final entry in expectedDimensions.entries) {
        for (final fps in AccordSettings.screenShareFpsOptions) {
          final settings = AccordSettings(
            screenShareResolution: entry.key,
            screenShareFps: fps,
          );
          final (w, h) = settings.screenShareDimensions;
          expect((w, h), entry.value);

          final config = buildScreenShareCaptureConfig(
            sourceId: 'screen:0',
            width: w,
            height: h,
            fps: settings.screenShareFps,
            bitrate: settings.screenShareBitrate,
            withAudio: true,
          );

          expect(config.encoding.maxBitrate, settings.screenShareBitrate);
          expect(config.encoding.maxFramerate, fps);
          expect(config.options.params.dimensions, VideoDimensions(w, h));
          expect(config.options.maxFrameRate, fps.toDouble());
          expect(config.options.captureScreenAudio, isTrue);
          expect(config.options.deviceId, 'screen:0');

          final constraints = config.options.toMediaConstraintsMap();
          expect(constraints['width'], w);
          expect(constraints['height'], h);
          expect(constraints['frameRate'], fps);
        }
      }
    });

    test('empty sourceId normalises to null and respects withAudio false', () {
      final config = buildScreenShareCaptureConfig(
        sourceId: '',
        withAudio: false,
      );
      expect(config.options.deviceId, isNull);
      expect(config.options.captureScreenAudio, isFalse);
      expect(config.options.params.dimensions, const VideoDimensions(1280, 720));
      expect(config.encoding.maxBitrate, defaultScreenShareBitrate);
      expect(config.encoding.maxFramerate, defaultScreenShareFps);
    });

    test('screenShareAudioPublishOptions uses high-quality stereo without DTX', () {
      expect(screenShareAudioPublishOptions.name, 'screen_share_audio');
      expect(
        screenShareAudioPublishOptions.encoding,
        AudioEncoding.presetMusicHighQualityStereo,
      );
      expect(screenShareAudioPublishOptions.dtx, isFalse);
    });
  });
}
