/// Voice messages: short mic recordings sent as an ordinary audio attachment
/// and recognised again on display by their file name, so servers and other
/// clients need nothing new to carry them.
library;

import 'package:record/record.dart' show AudioEncoder;

/// Longest voice message; recording stops and sends on its own at this point.
const Duration maxVoiceMessageDuration = Duration(minutes: 10);

/// Shorter recordings are treated as an accidental tap and discarded.
const Duration minVoiceMessageDuration = Duration(seconds: 1);

/// Encoders to try, best first: AAC in MP4 plays everywhere (Windows, Safari,
/// Android, Chrome), Opus in WebM is Firefox's compressed option, WAV is the
/// uncompressed last resort.
const List<AudioEncoder> voiceMessageEncoders = [
  AudioEncoder.aacLc,
  AudioEncoder.opus,
  AudioEncoder.wav,
];

/// The file extension of a recording made with [encoder]. Browsers wrap Opus
/// in WebM; native recorders use Ogg.
String voiceMessageExtension(AudioEncoder encoder, {required bool web}) =>
    switch (encoder) {
      AudioEncoder.aacLc => 'm4a',
      AudioEncoder.opus => web ? 'webm' : 'ogg',
      _ => 'wav',
    };

/// The MIME type of a recording made with [encoder]. Passed alongside the
/// recorded bytes so container formats that can hold either audio or video
/// (MP4, WebM) still upload and preview as audio.
String voiceMessageMimeType(AudioEncoder encoder, {required bool web}) =>
    switch (encoder) {
      AudioEncoder.aacLc => 'audio/mp4',
      AudioEncoder.opus => web ? 'audio/webm' : 'audio/ogg',
      _ => 'audio/wav',
    };

final RegExp _voiceMessageName = RegExp(
  r'^voice-message-\d{8}-\d{6}\.(m4a|webm|ogg|wav)$',
);

/// `voice-message-YYYYMMDD-HHMMSS.<extension>`, from the recording's start.
String voiceMessageFilename(DateTime startedAt, String extension) {
  String two(int v) => v.toString().padLeft(2, '0');
  final date =
      '${startedAt.year.toString().padLeft(4, '0')}'
      '${two(startedAt.month)}${two(startedAt.day)}';
  final time =
      '${two(startedAt.hour)}${two(startedAt.minute)}${two(startedAt.second)}';
  return 'voice-message-$date-$time.$extension';
}

/// Whether [filename] was produced by [voiceMessageFilename].
bool isVoiceMessageFilename(String filename) =>
    _voiceMessageName.hasMatch(filename);

/// `m:ss` for the recording timer. Negative durations (e.g. a wall-clock jump)
/// clamp to `0:00`.
String formatRecordingDuration(Duration elapsed) {
  final safe = elapsed.isNegative ? Duration.zero : elapsed;
  final minutes = safe.inMinutes;
  final seconds = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

/// Normalises a dBFS amplitude reading (`-60 dB` silence .. `0 dB` full scale)
/// to a `0.0`–`1.0` meter level. Non-finite readings (e.g. `-infinity` or `NaN`
/// during silence on some backends) clamp cleanly.
double normalizeRecordingLevel(double dbfs) {
  if (dbfs.isNaN || dbfs.isInfinite) {
    return dbfs == double.infinity ? 1.0 : 0.0;
  }
  return ((dbfs + 60) / 60).clamp(0.0, 1.0).toDouble();
}
