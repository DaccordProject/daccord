/// Platform storage for in-progress voice message recordings: a temporary file
/// on native platforms and an in-memory `blob:` URL on the web.
library;

import 'dart:typed_data';

import 'package:bonfire/features/messaging/utils/voice_recording_storage_web.dart'
    if (dart.library.io) 'package:bonfire/features/messaging/utils/voice_recording_storage_io.dart'
    as impl;

/// Allocates the output target passed to `AudioRecorder.start`. Native
/// platforms return a path under the system temporary directory; web returns
/// an empty string because `record_web` records into a browser blob.
Future<String> prepareVoiceRecordingPath(String filename) =>
    impl.prepareVoiceRecordingPath(filename);

/// Reads the recorded bytes from [result] and cleans up the underlying
/// temporary file (native) or revokes the object URL (web).
Future<Uint8List> readAndDeleteVoiceRecording(String result) =>
    impl.readAndDeleteVoiceRecording(result);

/// Best-effort cleanup of a discarded or failed recording target.
Future<void> discardVoiceRecording(String? result) =>
    impl.discardVoiceRecording(result);
