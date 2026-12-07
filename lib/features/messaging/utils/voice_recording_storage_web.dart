import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

Future<String> prepareVoiceRecordingPath(String filename) async => '';

Future<Uint8List> readAndDeleteVoiceRecording(String result) async {
  try {
    final response = await http.get(Uri.parse(result));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode} reading recording');
    }
    return response.bodyBytes;
  } finally {
    _revokeBlobUrl(result);
  }
}

Future<void> discardVoiceRecording(String? result) async {
  if (result == null || result.isEmpty) return;
  _revokeBlobUrl(result);
}

void _revokeBlobUrl(String url) {
  if (!url.startsWith('blob:')) return;
  try {
    web.URL.revokeObjectURL(url);
  } catch (_) {}
}
