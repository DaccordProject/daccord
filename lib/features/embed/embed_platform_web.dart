/// Web embed helpers. `daccordFramed` is set by `web/index.html` before the
/// app boots, where comparing `window.self` with `window.top` is trivial.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('daccordFramed')
external JSBoolean? get _framed;

const _flagKey = 'daccord.embed';

bool isFramedPage() => _framed?.toDart ?? false;

/// Storage can be unavailable (sandboxed frames, blocked third-party storage);
/// embed mode then simply isn't remembered across reloads.
bool readEmbedFlag() {
  try {
    return web.window.sessionStorage.getItem(_flagKey) == '1';
  } catch (_) {
    return false;
  }
}

void writeEmbedFlag(bool embed) {
  try {
    if (embed) {
      web.window.sessionStorage.setItem(_flagKey, '1');
    } else {
      web.window.sessionStorage.removeItem(_flagKey);
    }
  } catch (_) {}
}
