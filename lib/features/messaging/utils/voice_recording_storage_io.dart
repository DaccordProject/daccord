import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<String> prepareVoiceRecordingPath(String filename) async {
  final dir = await getTemporaryDirectory();
  return p.join(dir.path, filename);
}

Future<Uint8List> readAndDeleteVoiceRecording(String result) async {
  final file = File(result);
  try {
    return await file.readAsBytes();
  } finally {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best-effort cleanup; a transient file lock must not drop the recording.
    }
  }
}

Future<void> discardVoiceRecording(String? result) async {
  if (result == null || result.isEmpty) return;
  try {
    final file = File(result);
    if (await file.exists()) await file.delete();
  } catch (_) {
    // Already gone.
  }
}
