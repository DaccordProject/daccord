import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/services/voice_session.dart'
    show VoiceSessionState, applyAudioBitrateParameters;
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

void main() {
  group('captureDownscale', () {
    test('scales a high-DPI phone panel down to the chosen target', () {
      expect(captureDownscale(sourceLongSide: 3200, targetLongSide: 1280), 2.5);
      expect(
        captureDownscale(sourceLongSide: 2560, targetLongSide: 1280),
        2.0,
      );
    });

    test('never scales up or divides by zero', () {
      expect(captureDownscale(sourceLongSide: 800, targetLongSide: 1280), 1);
      expect(captureDownscale(sourceLongSide: 1280, targetLongSide: 1280), 1);
      expect(captureDownscale(sourceLongSide: 0, targetLongSide: 1280), 1);
      expect(captureDownscale(sourceLongSide: -10, targetLongSide: 1280), 1);
      expect(captureDownscale(sourceLongSide: 3200, targetLongSide: 0), 1);
      expect(captureDownscale(sourceLongSide: 3200, targetLongSide: -720), 1);
    });
  });

  group('screenShareCapturesApp', () {
    tearDown(() {
      debugScreenShareCapturesApp = null;
      debugDefaultTargetPlatformOverride = null;
    });

    test('is true on Android and iOS, false on desktop', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(screenShareCapturesApp, isTrue);

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(screenShareCapturesApp, isTrue);

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      expect(screenShareCapturesApp, isFalse);

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(screenShareCapturesApp, isFalse);

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(screenShareCapturesApp, isFalse);
    });

    test('honours debugScreenShareCapturesApp override', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      debugScreenShareCapturesApp = true;
      expect(screenShareCapturesApp, isTrue);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      debugScreenShareCapturesApp = false;
      expect(screenShareCapturesApp, isFalse);
    });
  });

  group('voiceGain', () {
    test('100% is unity, 0% is silent, 200% is double', () {
      expect(voiceGain(100), 1.0);
      expect(voiceGain(0), 0.0);
      expect(voiceGain(200), 2.0);
      expect(voiceGain(50), 0.5);
    });

    test('clamps out-of-range input to 0.0–2.0', () {
      expect(voiceGain(300), 2.0);
      expect(voiceGain(-50), 0.0);
    });
  });

  group('streamVolumeId', () {
    test('is kept apart from the voice volume ID and deterministic', () {
      expect(streamVolumeId('42'), isNot('42'));
      expect(streamVolumeId('42'), streamVolumeId('42'));
    });
  });

  group('maxRemoteVolumePercent', () {
    test('caps web sliders at 100 % and native sliders at 200 %', () {
      expect(maxRemoteVolumePercent(isWeb: true), 100);
      expect(maxRemoteVolumePercent(isWeb: false), 200);
    });
  });

  group('participantGain', () {
    test('defaults to the global gain when no user volume is set', () {
      expect(participantGain(outputGain: 1.0), 1.0);
      expect(participantGain(outputGain: 0.5), 0.5);
      expect(participantGain(outputGain: 1.0, userVolumePercent: 100), 1.0);
    });

    test('multiplies the global gain by the user volume', () {
      expect(participantGain(outputGain: 1.0, userVolumePercent: 50), 0.5);
      expect(participantGain(outputGain: 0.5, userVolumePercent: 150), 0.75);
      expect(participantGain(outputGain: 1.5, userVolumePercent: 0), 0.0);
    });

    test('clamps to the native ceiling', () {
      expect(participantGain(outputGain: 2.0, userVolumePercent: 200), 2.0);
      expect(participantGain(outputGain: 1.5, userVolumePercent: 150), 2.0);
      expect(participantGain(outputGain: 1.0, userVolumePercent: 300), 2.0);
    });

    test('clamps to 1.0 with the web ceiling', () {
      expect(
        participantGain(
          outputGain: 1.0,
          userVolumePercent: 200,
          maxGain: maxWebTrackGain,
        ),
        1.0,
      );
      expect(
        participantGain(
          outputGain: 0.5,
          userVolumePercent: 150,
          maxGain: maxWebTrackGain,
        ),
        0.75,
      );
    });

    test('is silent when the user is muted for us', () {
      expect(
        participantGain(
          outputGain: 2.0,
          userVolumePercent: 200,
          locallyMuted: true,
        ),
        0.0,
      );
    });

    test('never goes negative', () {
      expect(participantGain(outputGain: 1.0, userVolumePercent: -20), 0.0);
    });
  });

  group('micTransmits', () {
    test('follows the mute state when push-to-talk is off', () {
      expect(
        micTransmits(micWanted: true, pushToTalk: false, pttPressed: false),
        isTrue,
      );
      expect(
        micTransmits(micWanted: false, pushToTalk: false, pttPressed: true),
        isFalse,
      );
    });

    test('push-to-talk transmits only while pressed', () {
      expect(
        micTransmits(micWanted: true, pushToTalk: true, pttPressed: false),
        isFalse,
      );
      expect(
        micTransmits(micWanted: true, pushToTalk: true, pttPressed: true),
        isTrue,
      );
    });

    test('push-to-talk never overrides a self-mute', () {
      expect(
        micTransmits(micWanted: false, pushToTalk: true, pttPressed: true),
        isFalse,
      );
    });
  });

  group('VoiceAudioOptions', () {
    test('defaults keep every platform filter on at 96 kbps, no DTX, RED', () {
      const audio = VoiceAudioOptions();
      final capture = audio.captureOptions(null);
      expect(capture.noiseSuppression, isTrue);
      expect(capture.echoCancellation, isTrue);
      expect(capture.autoGainControl, isTrue);
      expect(capture.voiceIsolation, isTrue);
      expect(capture.deviceId, isNull);
      expect(audio.publishOptions.encoding?.maxBitrate, 96000);
      expect(audio.publishOptions.dtx, isFalse);
      expect(audio.publishOptions.red, isTrue);
    });

    test('turning noise suppression off also drops voice isolation', () {
      const audio = VoiceAudioOptions(noiseSuppression: false);
      final capture = audio.captureOptions('mic-1');
      expect(capture.noiseSuppression, isFalse);
      expect(capture.voiceIsolation, isFalse);
      expect(capture.echoCancellation, isTrue);
      expect(capture.autoGainControl, isTrue);
      expect(capture.deviceId, 'mic-1');
    });

    test('high quality raises the bitrate to 128 kbps mono with RED and no DTX', () {
      const audio = VoiceAudioOptions(highQuality: true);
      expect(audio.publishOptions.encoding?.maxBitrate, 128000);
      expect(audio.publishOptions.dtx, isFalse);
      expect(audio.publishOptions.red, isTrue);
    });

    test('captureDiffersFrom ignores bitrate-only changes', () {
      const standard = VoiceAudioOptions();
      const hq = VoiceAudioOptions(highQuality: true);
      const noNs = VoiceAudioOptions(noiseSuppression: false);
      const noAec = VoiceAudioOptions(echoCancellation: false);
      const noAgc = VoiceAudioOptions(autoGainControl: false);

      expect(hq.captureDiffersFrom(standard), isFalse);
      expect(noNs.captureDiffersFrom(standard), isTrue);
      expect(noAec.captureDiffersFrom(standard), isTrue);
      expect(noAgc.captureDiffersFrom(standard), isTrue);
    });

    test('maps from settings and compares by value', () {
      const settings = AccordSettings(
        voiceNoiseSuppression: false,
        voiceEchoCancellation: false,
        voiceAutoGainControl: false,
        voiceHighQualityAudio: true,
      );
      const expected = VoiceAudioOptions(
        noiseSuppression: false,
        echoCancellation: false,
        autoGainControl: false,
        highQuality: true,
      );
      expect(voiceAudioOptionsOf(settings), expected);
      expect(voiceAudioOptionsOf(settings).hashCode, expected.hashCode);
      expect(
        voiceAudioOptionsOf(const AccordSettings()),
        const VoiceAudioOptions(),
      );
    });
  });

  group('push-to-talk text-input focus guard', () {
    test('allows function keys and Ctrl/Alt/Meta while typing', () {
      expect(isPushToTalkAllowedWhileTyping(0x0007003a), isTrue); // F1
      expect(isPushToTalkAllowedWhileTyping(0x00070045), isTrue); // F12
      expect(isPushToTalkAllowedWhileTyping(0x00070068), isTrue); // F13
      expect(isPushToTalkAllowedWhileTyping(0x00070073), isTrue); // F24
      expect(isPushToTalkAllowedWhileTyping(0x000700e0), isTrue); // Control L
      expect(isPushToTalkAllowedWhileTyping(0x000700e4), isTrue); // Control R
      expect(isPushToTalkAllowedWhileTyping(0x000700e2), isTrue); // Alt L
      expect(isPushToTalkAllowedWhileTyping(0x000700e6), isTrue); // Alt R
      expect(isPushToTalkAllowedWhileTyping(0x000700e3), isTrue); // Meta L
      expect(isPushToTalkAllowedWhileTyping(0x000700e7), isTrue); // Meta R
    });

    test('suppresses printable keys and Shift while typing', () {
      expect(isPushToTalkAllowedWhileTyping(0x00070035), isFalse); // Backquote
      expect(isPushToTalkAllowedWhileTyping(0x00070019), isFalse); // V
      expect(isPushToTalkAllowedWhileTyping(0x0007002c), isFalse); // Space
      expect(isPushToTalkAllowedWhileTyping(0x000700e1), isFalse); // Shift L
      expect(isPushToTalkAllowedWhileTyping(0x000700e5), isFalse); // Shift R
    });

    test('triggers any key when no text input is focused', () {
      expect(
        shouldTriggerPushToTalkKeyDown(
          usbHidUsage: 0x00070035,
          textInputFocused: false,
        ),
        isTrue,
      );
      expect(
        shouldTriggerPushToTalkKeyDown(
          usbHidUsage: 0x00070035,
          textInputFocused: true,
        ),
        isFalse,
      );
      expect(
        shouldTriggerPushToTalkKeyDown(
          usbHidUsage: 0x00070042, // F9
          textInputFocused: true,
        ),
        isTrue,
      );
    });
  });

  group('applyAudioBitrateParameters', () {
    test('updates every existing RTP encoding maxBitrate in place', () {
      final params = rtc.RTCRtpParameters(
        encodings: [
          rtc.RTCRtpEncoding(rid: 'a', active: true, maxBitrate: 96000),
        ],
      );
      applyAudioBitrateParameters(params, 128000);
      expect(params.encodings, hasLength(1));
      expect(params.encodings!.first.rid, 'a');
      expect(params.encodings!.first.active, isTrue);
      expect(params.encodings!.first.maxBitrate, 128000);
    });

    test('seeds a single encoding when encodings are null or empty', () {
      final empty = rtc.RTCRtpParameters(encodings: []);
      applyAudioBitrateParameters(empty, 128000);
      expect(empty.encodings, hasLength(1));
      expect(empty.encodings!.first.maxBitrate, 128000);

      final missing = rtc.RTCRtpParameters();
      applyAudioBitrateParameters(missing, 96000);
      expect(missing.encodings, hasLength(1));
      expect(missing.encodings!.first.maxBitrate, 96000);
    });
  });

  group('normalizeDeviceId', () {
    test('empty / null becomes null (system default)', () {
      expect(normalizeDeviceId(null), isNull);
      expect(normalizeDeviceId(''), isNull);
    });

    test('a real id passes through', () {
      expect(normalizeDeviceId('mic-1'), 'mic-1');
    });
  });

  group('voiceAudioCaptureOptions', () {
    test('enables high-pass filter and disables typing-noise detection', () {
      final options = voiceAudioCaptureOptions(deviceId: 'mic-1');
      expect(options.deviceId, 'mic-1');
      expect(options.highPassFilter, isTrue);
      expect(options.typingNoiseDetection, isFalse);

      final defaultOptions = voiceAudioCaptureOptions(deviceId: '');
      expect(defaultOptions.deviceId, isNull);
      expect(defaultOptions.highPassFilter, isTrue);
      expect(defaultOptions.typingNoiseDetection, isFalse);

      final optional =
          defaultOptions.toMediaConstraintsMap()['optional']
              as List<Map<String, dynamic>>;
      expect(
        optional.any((m) => m['googHighpassFilter'] == true),
        isTrue,
      );
      expect(
        optional.any((m) => m['googTypingNoiseDetection'] == false),
        isTrue,
      );
    });
  });

  group('shouldAutoReconnect', () {
    test('reconnects on an unintentional drop while connected, once', () {
      expect(
        shouldAutoReconnect(
          intentional: false,
          stillConnected: true,
          alreadyAttempted: false,
        ),
        isTrue,
      );
    });

    test('does not reconnect when the drop was intentional', () {
      expect(
        shouldAutoReconnect(
          intentional: true,
          stillConnected: true,
          alreadyAttempted: false,
        ),
        isFalse,
      );
    });

    test('does not reconnect twice for the same drop', () {
      expect(
        shouldAutoReconnect(
          intentional: false,
          stillConnected: true,
          alreadyAttempted: true,
        ),
        isFalse,
      );
    });

    test('does not reconnect when no longer connected', () {
      expect(
        shouldAutoReconnect(
          intentional: false,
          stillConnected: false,
          alreadyAttempted: false,
        ),
        isFalse,
      );
    });
  });

  group('needsReconnect', () {
    test('true for dropped/failed/reconnecting, false for healthy', () {
      expect(needsReconnect(VoiceSessionState.disconnected), isTrue);
      expect(needsReconnect(VoiceSessionState.failed), isTrue);
      expect(needsReconnect(VoiceSessionState.reconnecting), isTrue);
      expect(needsReconnect(VoiceSessionState.connected), isFalse);
      expect(needsReconnect(VoiceSessionState.connecting), isFalse);
    });
  });

  group('isVoiceDoubleTap', () {
    final now = DateTime(2026, 1, 1, 12);

    test('a first click on a row is never a join', () {
      expect(isVoiceDoubleTap(null, now), isFalse);
    });

    test('a second click inside the window joins', () {
      expect(
        isVoiceDoubleTap(now.subtract(const Duration(milliseconds: 150)), now),
        isTrue,
      );
      expect(isVoiceDoubleTap(now.subtract(voiceDoubleTapWindow), now), isTrue);
    });

    test('a slow second click only re-selects', () {
      expect(
        isVoiceDoubleTap(
          now.subtract(voiceDoubleTapWindow + const Duration(milliseconds: 1)),
          now,
        ),
        isFalse,
      );
      expect(
        isVoiceDoubleTap(now.subtract(const Duration(seconds: 5)), now),
        isFalse,
      );
    });

    test('ignores a clock that jumped backwards', () {
      expect(
        isVoiceDoubleTap(now.add(const Duration(milliseconds: 100)), now),
        isFalse,
      );
    });
  });

  group('isMicPermissionError', () {
    test('recognises each platform\'s denial', () {
      // iOS / web: flutter_webrtc wraps the DOMException name in a string.
      expect(
        isMicPermissionError('Unable to getUserMedia: NotAllowedError'),
        isTrue,
      );
      // Android: GetUserMediaImpl's message.
      expect(isMicPermissionError(Exception('PermissionDenied')), isTrue);
      expect(
        isMicPermissionError('Unable to getUserMedia: permission denied'),
        isTrue,
      );
    });

    test('a device/transport failure is not a permission failure', () {
      expect(
        isMicPermissionError('Unable to getUserMedia: NotFoundError'),
        isFalse,
      );
      expect(
        isMicPermissionError(
          'LiveKit Exception: [TrackPublishException] Failed to publish track',
        ),
        isFalse,
      );
    });
  });

  group('describeMicFailure', () {
    test('a denied mic gets the actionable Settings hint', () {
      expect(
        describeMicFailure('Unable to getUserMedia: NotAllowedError'),
        micPermissionDeniedMessage,
      );
      expect(micPermissionDeniedMessage, contains('Settings'));
    });

    test('any other failure keeps the platform reason', () {
      expect(
        describeMicFailure('Unable to getUserMedia: NotFoundError'),
        'Microphone unavailable: NotFoundError',
      );
    });

    test('an empty reason still reads as a mic failure', () {
      expect(describeMicFailure(''), 'Microphone unavailable');
    });
  });

  group('resolveSpotlightIndex', () {
    test('keys selection by (userId, isScreen) rather than userId alone', () {
      final tiles = <SpotlightKey>[
        (userId: 'u1', isScreen: false),
        (userId: 'u2', isScreen: false),
        (userId: 'u2', isScreen: true),
      ];

      expect(
        resolveSpotlightIndex(
          tiles,
          spotlight: (userId: 'u2', isScreen: true),
          myId: 'u1',
        ),
        2,
      );
      expect(
        resolveSpotlightIndex(
          tiles,
          spotlight: (userId: 'u2', isScreen: false),
          myId: 'u1',
        ),
        1,
      );
    });

    test('pinned screen share does not fall back to that user\'s camera', () {
      final tiles = <SpotlightKey>[
        (userId: 'u1', isScreen: false),
        (userId: 'u2', isScreen: false),
      ];

      expect(
        resolveSpotlightIndex(
          tiles,
          spotlight: (userId: 'u2', isScreen: true),
          myId: 'u1',
        ),
        -1,
      );
    });

    test('prioritizes remote screen shares over the local user\'s own', () {
      final tiles = <SpotlightKey>[
        (userId: 'me', isScreen: false),
        (userId: 'me', isScreen: true),
        (userId: 'peer', isScreen: false),
        (userId: 'peer', isScreen: true),
      ];

      expect(resolveSpotlightIndex(tiles, myId: 'me'), 3);
    });

    test('falls back to local screen share when no remote user shares', () {
      final tiles = <SpotlightKey>[
        (userId: 'me', isScreen: false),
        (userId: 'me', isScreen: true),
        (userId: 'peer', isScreen: false),
      ];

      expect(resolveSpotlightIndex(tiles, myId: 'me'), 1);
    });

    test('returns -1 when no screen share is active and nothing is pinned', () {
      final tiles = <SpotlightKey>[
        (userId: 'me', isScreen: false),
        (userId: 'peer', isScreen: false),
      ];

      expect(resolveSpotlightIndex(tiles, myId: 'me'), -1);
    });
  });
}
