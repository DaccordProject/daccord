import 'package:bonfire/features/voice/utils/voice_stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('webRtcStatsTimestampToMs', () {
    test('converts native microseconds to milliseconds', () {
      expect(webRtcStatsTimestampToMs(1000000, isWeb: false), 1000);
      expect(webRtcStatsTimestampToMs(3000000, isWeb: false), 3000);
    });

    test('keeps web milliseconds unchanged', () {
      expect(webRtcStatsTimestampToMs(1000, isWeb: true), 1000);
      expect(webRtcStatsTimestampToMs(3000.5, isWeb: true), 3000.5);
    });

    test('handles zero, negative, and non-finite timestamps safely', () {
      expect(webRtcStatsTimestampToMs(0, isWeb: false), 0);
      expect(webRtcStatsTimestampToMs(-500, isWeb: true), 0);
      expect(webRtcStatsTimestampToMs(double.nan, isWeb: false), 0);
      expect(webRtcStatsTimestampToMs(double.infinity, isWeb: true), 0);
    });
  });

  group('summarizeVoiceStream', () {
    test('bitrate comes from the byte delta over the interval', () {
      const a = VoiceStreamSample(timestampMs: 1000, bytes: 10000, packets: 50);
      const b = VoiceStreamSample(
        timestampMs: 3000,
        bytes: 34000,
        packets: 150,
      );
      // 24 000 bytes in 2 s = 96 kbps.
      expect(summarizeVoiceStream(b, previous: a).kbps, closeTo(96, 0.01));
      expect(summarizeVoiceStream(b).kbps, 0);
    });

    test('bitrate stays 0 on non-increasing timestamps or counter reset', () {
      const a = VoiceStreamSample(timestampMs: 3000, bytes: 34000, packets: 50);
      const sameTs = VoiceStreamSample(
        timestampMs: 3000,
        bytes: 40000,
        packets: 60,
      );
      const backwardTs = VoiceStreamSample(
        timestampMs: 2000,
        bytes: 40000,
        packets: 60,
      );
      const resetBytes = VoiceStreamSample(
        timestampMs: 5000,
        bytes: 1000,
        packets: 10,
      );
      expect(summarizeVoiceStream(sameTs, previous: a).kbps, 0);
      expect(summarizeVoiceStream(backwardTs, previous: a).kbps, 0);
      expect(summarizeVoiceStream(resetBytes, previous: a).kbps, 0);
    });

    test('loss is lost over lost plus delivered and handles edge values', () {
      const s = VoiceStreamSample(
        timestampMs: 1,
        bytes: 1,
        packets: 95,
        packetsLost: 5,
      );
      expect(summarizeVoiceStream(s).lossPercent, closeTo(5, 0.001));
      expect(
        summarizeVoiceStream(
          const VoiceStreamSample(timestampMs: 1, bytes: 1, packets: 10),
        ).lossPercent,
        isNull,
      );
      // RFC 3550 allows negative packetsLost when packets are duplicated.
      expect(
        summarizeVoiceStream(
          const VoiceStreamSample(
            timestampMs: 1,
            bytes: 1,
            packets: 50,
            packetsLost: -3,
          ),
        ).lossPercent,
        0,
      );
      expect(
        summarizeVoiceStream(
          const VoiceStreamSample(
            timestampMs: 1,
            bytes: 0,
            packets: 0,
            packetsLost: 0,
          ),
        ).lossPercent,
        0,
      );
    });

    test('jitter, RTT and concealment convert to ms and percent', () {
      const s = VoiceStreamSample(
        timestampMs: 1,
        bytes: 1,
        packets: 1,
        jitterSeconds: 0.012,
        roundTripSeconds: 0.045,
        concealedSamples: 4800,
        totalSamplesDuration: 10, // 10 s at 48 kHz = 480 000 samples
        clockRate: 48000,
        codec: 'audio/opus',
        channels: 1,
      );
      final sum = summarizeVoiceStream(s);
      expect(sum.jitterMs, closeTo(12, 0.001));
      expect(sum.roundTripMs, closeTo(45, 0.001));
      expect(sum.concealedPercent, closeTo(1, 0.001));
      expect(sum.codecLabel, 'Opus 48 kHz mono');
    });

    test('handles missing, zero, negative, and non-finite optional fields', () {
      const minimal = VoiceStreamSample(timestampMs: 1000, bytes: 0, packets: 0);
      final minSummary = summarizeVoiceStream(minimal);
      expect(minSummary.kbps, 0);
      expect(minSummary.lossPercent, isNull);
      expect(minSummary.jitterMs, isNull);
      expect(minSummary.roundTripMs, isNull);
      expect(minSummary.concealedPercent, isNull);
      expect(minSummary.codecLabel, isNull);

      const invalid = VoiceStreamSample(
        timestampMs: double.nan,
        bytes: 100,
        packets: 10,
        packetsLost: double.nan,
        jitterSeconds: -0.5,
        roundTripSeconds: double.infinity,
        concealedSamples: 100,
        totalSamplesDuration: 0,
        clockRate: 0,
      );
      final invSummary = summarizeVoiceStream(invalid, previous: minimal);
      expect(invSummary.kbps, 0);
      expect(invSummary.lossPercent, isNull);
      expect(invSummary.jitterMs, isNull);
      expect(invSummary.roundTripMs, isNull);
      expect(invSummary.concealedPercent, isNull);
    });

    test('concealment defaults clock rate to 48 kHz and clamps to 100%', () {
      const s = VoiceStreamSample(
        timestampMs: 1,
        bytes: 1,
        packets: 1,
        concealedSamples: 96000,
        totalSamplesDuration: 1,
      );
      expect(summarizeVoiceStream(s).concealedPercent, 100);
    });
  });

  group('gradeVoiceStream', () {
    VoiceStreamSummary s(double? loss, double? concealed) => VoiceStreamSummary(
      kbps: 64,
      lossPercent: loss,
      concealedPercent: concealed,
    );
    test('grades on the worse of loss and concealment', () {
      expect(gradeVoiceStream(s(0.2, 0.5)), VoiceLinkGrade.good);
      expect(gradeVoiceStream(s(2, 0)), VoiceLinkGrade.fair);
      expect(gradeVoiceStream(s(0, 7)), VoiceLinkGrade.poor);
      expect(gradeVoiceStream(s(null, null)), VoiceLinkGrade.good);
    });
  });

  test('codecLabel handles missing and malformed parts', () {
    expect(codecLabel(null), isNull);
    expect(codecLabel(''), isNull);
    expect(codecLabel('audio/'), isNull);
    expect(codecLabel('audio/opus'), 'Opus');
    expect(
      codecLabel('audio/opus', clockRate: 48000, channels: 2),
      'Opus 48 kHz stereo',
    );
    expect(
      codecLabel('audio/opus', clockRate: 0, channels: -1),
      'Opus',
    );
  });
}
