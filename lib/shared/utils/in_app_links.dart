/// Opens `daccord://navigate/…` links from inside the app (a pasted message or
/// channel link, "Copy message link", or a forwarded message's jump link)
/// through the same handler the OS uses for deep links, instead of bouncing
/// them through the platform — which a browser cannot do for a custom scheme.
///
/// Only `navigate` destinations (already-connected spaces/channels/messages)
/// are dispatched from message content; `connect`, `invite`, and `federate`
/// links stay out of untrusted markdown auto-execution.
library;

import 'package:bonfire/features/server/utils/server_uri.dart';

/// Builds the link to message [messageId] in [channelId] of [spaceId]; opening
/// it focuses the channel and shows the message.
String messageLink({
  required String spaceId,
  required String channelId,
  required String messageId,
}) =>
    '${channelLink(spaceId: spaceId, channelId: channelId)}'
    '?msg=${Uri.encodeQueryComponent(messageId)}';

/// Builds the link to [channelId] in [spaceId].
String channelLink({required String spaceId, required String channelId}) =>
    'daccord://navigate/${Uri.encodeComponent(spaceId)}/'
    '${Uri.encodeComponent(channelId)}';

class InAppLinks {
  InAppLinks._();

  static void Function(Uri uri)? _handler;

  /// Installs the app's deep-link [handler] (the main window does this).
  static void register(void Function(Uri uri) handler) => _handler = handler;

  /// Removes [handler] if it is still the installed one.
  static void unregister(void Function(Uri uri) handler) {
    if (_handler == handler) _handler = null;
  }

  /// Whether [href] is a valid `daccord://navigate/…` destination link.
  static bool isNavigationLink(String href) {
    final trimmed = href.trim();
    if (!trimmed.startsWith('daccord://')) return false;
    final parsed = ServerUri.parseDeepLink(trimmed);
    return parsed != null && parsed.route == 'navigate';
  }

  /// Opens [href] in the app when it is a valid `daccord://navigate/…` link
  /// and a handler is installed. Returns `false` for anything else, so the
  /// caller falls back to the external URL policy as before.
  static bool open(String href) {
    final handler = _handler;
    if (handler == null) return false;
    final trimmed = href.trim();
    if (!isNavigationLink(trimmed)) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    handler(uri);
    return true;
  }
}
