import 'dart:typed_data';

import 'package:bonfire/features/messaging/utils/attachment_types.dart';
import 'package:bonfire/features/messaging/utils/voice_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart' show AudioEncoder;

Uint8List _bytes(List<int> head, {int pad = 0}) =>
    Uint8List.fromList([...head, ...List.filled(pad, 0)]);

final _isomMp4 = _bytes([0, 0, 0, 0x18, ...'ftypisom'.codeUnits], pad: 8);
final _webm = _bytes([
  0x1A,
  0x45,
  0xDF,
  0xA3,
  ...List.filled(20, 0x00),
  ...'webm'.codeUnits,
  ...List.filled(20, 0x00),
]);

void main() {
  group('voice message file names', () {
    test('are stamped with the recording start and recognised again', () {
      for (final ext in ['m4a', 'webm', 'ogg', 'wav']) {
        final name = voiceMessageFilename(
          DateTime(2026, 10, 22, 9, 5, 7),
          ext,
        );
        expect(name, 'voice-message-20261022-090507.$ext');
        expect(isVoiceMessageFilename(name), isTrue);
      }
    });

    test('ordinary audio files and malformed names are not voice messages', () {
      expect(isVoiceMessageFilename('song.mp3'), isFalse);
      expect(isVoiceMessageFilename('voice-message.m4a'), isFalse);
      expect(
        isVoiceMessageFilename('voice-message-20261022-090507.mp3'),
        isFalse,
      );
      expect(
        isVoiceMessageFilename('prefix-voice-message-20261022-090507.m4a'),
        isFalse,
      );
      expect(
        isVoiceMessageFilename('voice-message-20261022-090507.m4a.txt'),
        isFalse,
      );
    });
  });

  group('voiceMessageExtension & voiceMessageMimeType', () {
    test('AAC records to m4a / audio/mp4 everywhere', () {
      expect(voiceMessageExtension(AudioEncoder.aacLc, web: true), 'm4a');
      expect(voiceMessageExtension(AudioEncoder.aacLc, web: false), 'm4a');
      expect(voiceMessageMimeType(AudioEncoder.aacLc, web: true), 'audio/mp4');
      expect(voiceMessageMimeType(AudioEncoder.aacLc, web: false), 'audio/mp4');
    });

    test('Opus is WebM in browsers and Ogg natively', () {
      expect(voiceMessageExtension(AudioEncoder.opus, web: true), 'webm');
      expect(voiceMessageExtension(AudioEncoder.opus, web: false), 'ogg');
      expect(voiceMessageMimeType(AudioEncoder.opus, web: true), 'audio/webm');
      expect(voiceMessageMimeType(AudioEncoder.opus, web: false), 'audio/ogg');
    });

    test('anything else falls back to WAV', () {
      expect(voiceMessageExtension(AudioEncoder.wav, web: true), 'wav');
      expect(voiceMessageMimeType(AudioEncoder.wav, web: true), 'audio/wav');
    });

    test('AAC is preferred over Opus and WAV', () {
      expect(voiceMessageEncoders.first, AudioEncoder.aacLc);
      expect(voiceMessageEncoders.last, AudioEncoder.wav);
    });
  });

  group('formatRecordingDuration', () {
    test('shows minutes and padded seconds', () {
      expect(formatRecordingDuration(Duration.zero), '0:00');
      expect(formatRecordingDuration(const Duration(seconds: 9)), '0:09');
      expect(
        formatRecordingDuration(const Duration(minutes: 9, seconds: 59)),
        '9:59',
      );
      expect(formatRecordingDuration(maxVoiceMessageDuration), '10:00');
    });

    test('clamps negative durations to 0:00', () {
      expect(formatRecordingDuration(const Duration(seconds: -3)), '0:00');
    });
  });

  group('normalizeRecordingLevel', () {
    test('maps -60..0 dBFS linearly to 0..1 and clamps out-of-range values', () {
      expect(normalizeRecordingLevel(-60), 0.0);
      expect(normalizeRecordingLevel(-30), 0.5);
      expect(normalizeRecordingLevel(0), 1.0);
      expect(normalizeRecordingLevel(-160), 0.0);
      expect(normalizeRecordingLevel(6), 1.0);
    });

    test('guards non-finite dBFS readings', () {
      expect(normalizeRecordingLevel(double.nan), 0.0);
      expect(normalizeRecordingLevel(double.negativeInfinity), 0.0);
      expect(normalizeRecordingLevel(double.infinity), 1.0);
    });
  });

  test('limits are a second to ten minutes', () {
    expect(minVoiceMessageDuration, const Duration(seconds: 1));
    expect(maxVoiceMessageDuration, const Duration(minutes: 10));
  });

  group('voice message MIME & inline preview detection', () {
    test('MP4-branded .m4a and WebM voice recordings upload as audio', () {
      final m4a = PendingAttachment.fromBytes(
        name: 'voice-message-20261022-090507.m4a',
        bytes: _isomMp4,
        platformMimeType: 'audio/mp4',
      );
      expect(m4a.contentType, 'audio/mp4');
      expect(m4a.preview, AttachmentPreview.audio);

      final webm = PendingAttachment.fromBytes(
        name: 'voice-message-20261022-090507.webm',
        bytes: _webm,
        platformMimeType: 'audio/webm',
      );
      expect(webm.contentType, 'audio/webm');
      expect(webm.preview, AttachmentPreview.audio);
    });

    test('voice messages labelled video/mp4 or video/webm still preview as audio', () {
      expect(
        attachmentPreviewFor(
          contentType: 'video/webm',
          filename: 'voice-message-20261022-090507.webm',
        ),
        AttachmentPreview.audio,
      );
      expect(
        attachmentPreviewFor(
          contentType: 'video/mp4',
          filename: 'voice-message-20261022-090507.m4a',
        ),
        AttachmentPreview.audio,
      );
      expect(
        attachmentPreviewFor(
          contentType: null,
          filename: 'voice-message-20261022-090507.webm',
        ),
        AttachmentPreview.audio,
      );
    });

    test('ordinary video .webm and .mp4 attachments stay video previews', () {
      expect(
        attachmentPreviewFor(contentType: 'video/webm', filename: 'clip.webm'),
        AttachmentPreview.video,
      );
      expect(
        attachmentPreviewFor(contentType: 'video/mp4', filename: 'movie.mp4'),
        AttachmentPreview.video,
      );
    });
  });
}
