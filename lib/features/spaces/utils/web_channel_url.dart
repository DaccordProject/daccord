/// Keeps the web browser's address bar synchronized with the active channel
/// (`/spaces?space=…&channel=…`) so Refresh, Back/Forward, and Share work.
///
/// Browser history access is isolated behind conditional imports
/// (`web_channel_url_stub.dart` / `web_channel_url_web.dart`) so native iOS,
/// Android, macOS, Linux, and Windows targets compile cleanly without
/// referencing `package:web`.
library;

import 'package:bonfire/features/spaces/utils/web_channel_url_stub.dart'
    if (dart.library.js_interop) 'package:bonfire/features/spaces/utils/web_channel_url_web.dart'
    as platform;
import 'package:flutter/foundation.dart';

/// Builds the `/spaces?space=…&channel=…` route URI for [spaceId] and
/// [channelId], or `null` when either identifier is empty.
Uri? buildWebChannelRouteUri({
  required String spaceId,
  required String channelId,
}) {
  final space = spaceId.trim();
  final channel = channelId.trim();
  if (space.isEmpty || channel.isEmpty) return null;
  return Uri(
    path: '/spaces',
    queryParameters: <String, String>{'space': space, 'channel': channel},
  );
}

/// Returns whether [current] already represents the same channel route as
/// [target], accounting for hosted subpath prefixes (e.g. `/app/spaces`).
bool isSameWebChannelRoute({required Uri current, required Uri target}) {
  final rawPath = current.path;
  final path = rawPath.length > 1 && rawPath.endsWith('/')
      ? rawPath.substring(0, rawPath.length - 1)
      : rawPath;
  if (path != target.path && !path.endsWith('/spaces')) return false;
  return current.queryParameters['space'] == target.queryParameters['space'] &&
      current.queryParameters['channel'] == target.queryParameters['channel'];
}

/// Mirrors the active [spaceId]/[channelId] into the browser address bar on
/// web, no-oping on native targets or when the browser URL already matches.
///
/// Set [replace] to replace the current history entry (used when auto-opening
/// the default channel from bare `/spaces`) rather than pushing a new one.
///
/// Optional [currentUri] and [onUpdate] parameters let pure unit tests cover
/// the URI construction and deduplication logic off the web.
bool syncWebChannelUrl({
  required String spaceId,
  required String channelId,
  bool replace = false,
  @visibleForTesting Uri? currentUri,
  @visibleForTesting void Function(Uri uri, {required bool replace})? onUpdate,
}) {
  final target = buildWebChannelRouteUri(
    spaceId: spaceId,
    channelId: channelId,
  );
  if (target == null) return false;

  if (onUpdate != null) {
    if (currentUri != null &&
        isSameWebChannelRoute(current: currentUri, target: target)) {
      return false;
    }
    onUpdate(target, replace: replace);
    return true;
  }

  if (!kIsWeb) return false;
  final current = currentUri ?? platform.readCurrentBrowserUri();
  if (current != null &&
      isSameWebChannelRoute(current: current, target: target)) {
    return false;
  }
  platform.updateBrowserChannelRoute(target, replace: replace);
  return true;
}
