/// Web implementation of channel URL sync using `package:web` to inspect the
/// current location and [SystemNavigator.routeInformationUpdated] so Flutter's
/// `PathUrlStrategy` and `go_router` Back/Forward navigation stay in sync
/// (including any `<base href>` subpath).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

Uri? readCurrentBrowserUri() {
  try {
    return Uri.tryParse(web.window.location.href);
  } catch (_) {
    return null;
  }
}

void updateBrowserChannelRoute(Uri uri, {required bool replace}) {
  unawaited(
    SystemNavigator.routeInformationUpdated(uri: uri, replace: replace),
  );
}
