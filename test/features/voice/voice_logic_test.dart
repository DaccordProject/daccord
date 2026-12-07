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

  group('normalizeDeviceId', () {
    test('empty / null becomes null (system default)', () {
      expect(normalizeDeviceId(null), isNull);
      expect(normalizeDeviceId(''), isNull);
    });

    test('a real id passes through', () {
      expect(normalizeDeviceId('mic-1'), 'mic-1');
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
}
