/// Embed mode: the web client running as a single-space chat room inside
/// another site, typically an `<iframe>` on a project's static page.
///
/// Embed mode replaces the space rail with a compact account column and skips
/// the first-run tour and release-notes dialogs, so a host page shows one
/// space rather than the whole app. It is decided once per page load:
///
/// * a framed page is always embedded, because the full app's chrome (space
///   list, account switcher, discovery) is meaningless inside another site;
/// * `?embed=1` opts an unframed tab in (handy for previewing an embed URL),
///   and `?embed=0` opts it back out;
/// * the choice is remembered in the tab's `sessionStorage`, because the
///   client rewrites its URL once it navigates and a reload would otherwise
///   drop the parameter.
///
/// Which space opens is a separate concern: the page's `?connect=` entry link
/// (see `ServerUri.webEntryLink`) feeds the ordinary deep-link flow.
/// See `docs/administration/embedding.md`.
library;

import 'package:bonfire/features/embed/embed_platform_stub.dart'
    if (dart.library.js_interop) 'package:bonfire/features/embed/embed_platform_web.dart'
    as platform;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether this page load runs in embed mode. `main()` overrides it with
/// [detectEmbedMode]; everywhere else (and in tests) it defaults to false.
final embedModeProvider = Provider<bool>((ref) => false);

/// Resolves embed mode from the page's own URL, whether it is framed, and the
/// tab's remembered choice. Pure so it can be tested off the web.
@visibleForTesting
({bool embed, bool? remember}) resolveEmbedMode({
  required Uri page,
  required bool framed,
  required bool remembered,
}) {
  final param = page.queryParameters['embed']?.trim().toLowerCase();
  final bool? requested = switch (param) {
    '1' || 'true' || 'yes' => true,
    '0' || 'false' || 'no' => false,
    _ => null,
  };
  return (embed: framed || (requested ?? remembered), remember: requested);
}

/// Detects embed mode for the running page. Always false off the web.
bool detectEmbedMode() {
  if (!kIsWeb) return false;
  final resolved = resolveEmbedMode(
    page: Uri.base,
    framed: platform.isFramedPage(),
    remembered: platform.readEmbedFlag(),
  );
  final remember = resolved.remember;
  if (remember != null) platform.writeEmbedFlag(remember);
  return resolved.embed;
}
