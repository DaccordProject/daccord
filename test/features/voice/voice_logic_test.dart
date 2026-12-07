import 'package:bonfire/features/voice/services/voice_session.dart'
    show VoiceSessionState;
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
