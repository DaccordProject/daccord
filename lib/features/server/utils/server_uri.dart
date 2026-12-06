import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/server/models/accord_server.dart';

/// A parsed "Add a Server" URL or `daccord://` deep link.
///
/// Ports the reference client's `parse_server_url` (Enter-URL field) and
/// `UriHandler.parse_uri` (deep links) so the Flutter client accepts the same
/// share/connect strings.
class ParsedServerUrl {
  /// The resolved server (base/gateway/CDN URLs). Null only for `navigate`
  /// links, which target an already-connected server by space id.
  final AccordServer? server;

  /// One of `connect`, `invite`, or `navigate` for deep links; `connect` for a
  /// plain Enter-URL string.
  final String route;

  /// An optional auth token carried in `?token=` (lets a link pre-authenticate).
  final String? token;

  /// An optional invite code carried in `?invite=` or an `invite/` deep link.
  final String? invite;

  /// A space slug/name from the `#space-name` fragment or `connect/<slug>`.
  final String? spaceName;

  /// A channel name carried by a connect link's `?channel=` parameter.
  /// Navigate links use [channelId] instead.
  final String? channelName;

  /// For `navigate` links: the target space id (and optional channel/message).
  final String? spaceId;
  final String? channelId;
  final String? messageId;

  /// For `federate` links: the remote home domain hosting the space to join.
  final String? domain;

  const ParsedServerUrl({
    this.server,
    this.route = 'connect',
    this.token,
    this.invite,
    this.spaceName,
    this.channelName,
    this.spaceId,
    this.channelId,
    this.messageId,
    this.domain,
  });

  bool get hasInvite => invite != null && invite!.isNotEmpty;
}

/// Parsing for "Add a Server" URLs and `daccord://` deep links.
class ServerUri {
  /// Parses the Enter-URL field's format:
  /// `[protocol://]host[:port][#space-name][?token=value&invite=code]`.
  ///
  /// Mirrors the reference `add_server_dialog.gd::parse_server_url`: query is
  /// stripped first (it can follow the fragment), then the `#space-name`
  /// fragment, then `https://` is assumed when no scheme is present.
  static ParsedServerUrl? parseServerUrl(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('daccord://')) return parseDeepLink(text);
    final universal = parseDeepLink(text);
    if (universal != null) return universal;

    String? token;
    String? invite;
    String? spaceName;

    final qPos = text.indexOf('?');
    if (qPos != -1) {
      final query = text.substring(qPos + 1);
      text = text.substring(0, qPos);
      final params = _parseQuery(query);
      if (params == null) return null;
      token = params['token'];
      invite = params['invite'];
    }

    final hPos = text.indexOf('#');
    if (hPos != -1) {
      final namePart = text.substring(hPos + 1);
      if (namePart.isNotEmpty) spaceName = namePart;
      text = text.substring(0, hPos);
    }

    if (text.isEmpty) return null;

    // Recognize HTTP(S) invite landing URLs (`https://host[:port]/invite/<code>`).
    final invitePathMatch = _extractHttpInvitePath(text);
    if (invitePathMatch != null) {
      text = invitePathMatch.origin;
      invite ??= invitePathMatch.code;
    }

    final AccordServer server;
    try {
      server = AccordServer.fromBaseUrl(text);
    } on FormatException {
      return null;
    }
    return ParsedServerUrl(
      server: server,
      route: 'connect',
      token: _blankToNull(token),
      invite: _blankToNull(invite),
      spaceName: spaceName,
    );
  }

  /// Extracts a raw invite code from either a bare code (e.g. copied from
  /// `/invite/{code}`) or a pasted invite URL (`daccord://invite/...`,
  /// `https://www.daccord.gg/open/invite/...`, `https://host/invite/<code>`,
  /// or `...?invite=<code>`). Returns null when [raw] is blank.
  static String? extractInviteCode(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final deepLink = parseDeepLink(text);
    if (deepLink != null && deepLink.hasInvite) return deepLink.invite;

    final parsedUrl = parseServerUrl(text);
    if (parsedUrl != null && parsedUrl.hasInvite) return parsedUrl.invite;

    final uri = Uri.tryParse(text);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      final queryInvite = _blankToNull(uri.queryParameters['invite']?.trim());
      if (queryInvite != null) return queryInvite;
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.length == 2 &&
          segments[0] == 'invite' &&
          _isAlphanumeric(segments[1])) {
        return segments[1];
      }
    }

    return text;
  }

  static ({String origin, String code})? _extractHttpInvitePath(String text) {
    final candidate = text.contains('://') ? text : 'https://$text';
    final uri = Uri.tryParse(candidate);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length != 2 ||
        segments[0] != 'invite' ||
        !_isAlphanumeric(segments[1])) {
      return null;
    }
    final origin = uri.hasPort
        ? '${uri.scheme}://${uri.host}:${uri.port}'
        : '${uri.scheme}://${uri.host}';
    return (origin: origin, code: segments[1]);
  }

  /// Returns the first command-line argument that parses as a supported
  /// Daccord deep link (`daccord://...` or `https://www.daccord.gg/open/...`),
  /// or null when none is present.
  static Uri? extractDeepLinkFromArgs(List<String> args) {
    for (final arg in args) {
      final trimmed = arg.trim();
      if (trimmed.isEmpty) continue;
      if (parseDeepLink(trimmed) != null) {
        return Uri.tryParse(trimmed);
      }
    }
    return null;
  }

  /// Parses either a `daccord://` deep link or its public Universal Link form
  /// at `https://www.daccord.gg/open/...`. Supported routes (matching
  /// `uri_handler.gd`):
  ///   `daccord://connect/<host>[:<port>][/<space-slug>][?token=&invite=]`
  ///   `daccord://invite/<code>@<host>[:<port>]`
  ///   `daccord://navigate/<space-id>[/<channel-id>][?msg=<message-id>]`
  ///   `daccord://federate/<space-id>@<home-domain>`
  static ParsedServerUrl? parseDeepLink(String uri) {
    var text = uri.trim();
    const scheme = 'daccord://';
    if (text.startsWith(scheme)) {
      text = text.substring(scheme.length);
    } else {
      final web = Uri.tryParse(text);
      if (web == null ||
          web.scheme != 'https' ||
          (web.host != 'www.daccord.gg' && web.host != 'daccord.gg') ||
          web.userInfo.isNotEmpty ||
          web.hasPort ||
          !web.path.startsWith('/open/')) {
        return null;
      }
      text = web.path.substring('/open/'.length);
      if (web.hasQuery) text += '?${web.query}';
    }
    if (text.isEmpty) return null;

    final slash = text.indexOf('/');
    if (slash == -1) return null;
    final route = text.substring(0, slash);
    final payload = text.substring(slash + 1);
    if (payload.isEmpty) return null;

    switch (route) {
      case 'connect':
        return _parseConnect(payload);
      case 'invite':
        return _parseInvite(payload);
      case 'navigate':
        return _parseNavigate(payload);
      case 'federate':
        return _parseFederate(payload);
      default:
        return null;
    }
  }

  /// Converts the web client's own page URL into the equivalent connect deep
  /// link, so a site can link or iframe
  /// `https://daccord.gg/chat/?connect=<host>[:<port>][/<space-slug>]&channel=<name>&invite=<code>`
  /// and land in that space through the ordinary `connect` flow.
  ///
  /// `connect` takes the same `host[:port][/space-slug]` payload as
  /// `daccord://connect/…`. Auth tokens are deliberately not accepted: a page
  /// URL is visible to the embedding site and its logs. Returns null when the
  /// page carries no (valid) entry.
  static Uri? webEntryLink(Uri page) {
    final params = page.queryParameters;
    final connect = params['connect']?.trim();
    if (connect == null || connect.isEmpty) return null;
    final slash = connect.indexOf('/');
    final authority = slash == -1 ? connect : connect.substring(0, slash);
    final slug = slash == -1 ? '' : connect.substring(slash + 1);
    if (slug.contains('/') || hostFromAuthority(authority) == null) return null;

    final query = <String, String>{
      if (_blankToNull(params['channel']?.trim()) case final channel?)
        'channel': channel,
      if (_blankToNull(params['invite']?.trim()) case final invite?)
        'invite': invite,
    };
    final link = StringBuffer('daccord://connect/$authority');
    if (slug.isNotEmpty) link.write('/${Uri.encodeComponent(slug)}');
    if (query.isNotEmpty) link.write('?${Uri(queryParameters: query).query}');
    final text = link.toString();
    return parseDeepLink(text) == null ? null : Uri.parse(text);
  }

  /// Parses `daccord://federate/<space-id>@<home-domain>` — join a space homed
  /// on a remote federated server. The current connection performs the join.
  static ParsedServerUrl? _parseFederate(String payload) {
    final at = payload.lastIndexOf('@');
    if (at <= 0 || at == payload.length - 1) return null;
    final spaceId = payload.substring(0, at);
    final authority = payload.substring(at + 1);
    if (hostFromAuthority(authority) == null) return null;
    return ParsedServerUrl(
      route: 'federate',
      spaceId: spaceId,
      domain: authority,
    );
  }

  static ParsedServerUrl? _parseConnect(String payload) {
    String? token;
    String? invite;
    String? channelName;
    String? spaceSlug;

    final qPos = payload.indexOf('?');
    if (qPos != -1) {
      final params = _parseQuery(payload.substring(qPos + 1));
      if (params == null) return null;
      payload = payload.substring(0, qPos);
      token = params['token'];
      invite = params['invite'];
      channelName = params['channel'];
    }

    final slugPos = payload.indexOf('/');
    if (slugPos != -1) {
      final slugPart = payload.substring(slugPos + 1);
      if (slugPart.isNotEmpty) {
        spaceSlug = _decodeComponent(slugPart);
        if (spaceSlug == null) return null;
      }
      payload = payload.substring(0, slugPos);
    }
    if (hostFromAuthority(payload) == null) return null;

    return ParsedServerUrl(
      server: AccordServer.fromBaseUrl(_baseUrlFor(payload)),
      route: 'connect',
      token: _blankToNull(token),
      invite: _blankToNull(invite),
      spaceName: spaceSlug,
      channelName: _blankToNull(channelName),
    );
  }

  static ParsedServerUrl? _parseInvite(String payload) {
    final at = payload.indexOf('@');
    if (at <= 0) return null;
    final code = payload.substring(0, at);
    final authority = payload.substring(at + 1);
    if (!_isAlphanumeric(code) || hostFromAuthority(authority) == null) {
      return null;
    }
    return ParsedServerUrl(
      server: AccordServer.fromBaseUrl(_baseUrlFor(authority)),
      route: 'invite',
      invite: code,
    );
  }

  static ParsedServerUrl? _parseNavigate(String payload) {
    String? messageId;
    final qPos = payload.indexOf('?');
    if (qPos != -1) {
      final params = _parseQuery(payload.substring(qPos + 1));
      if (params == null) return null;
      payload = payload.substring(0, qPos);
      messageId = params['msg'];
    }
    final parts = payload.split('/');
    if (parts.isEmpty || parts.first.isEmpty || parts.length > 2) return null;
    final spaceId = _decodeComponent(parts[0]);
    final channelId = parts.length > 1 && parts[1].isNotEmpty
        ? _decodeComponent(parts[1])
        : null;
    if (spaceId == null ||
        channelId == null && parts.length > 1 && parts[1].isNotEmpty) {
      return null;
    }
    if (messageId != null && channelId == null) return null;
    return ParsedServerUrl(
      route: 'navigate',
      spaceId: spaceId,
      channelId: channelId,
      messageId: _blankToNull(messageId),
    );
  }

  /// The bare host of a `host[:port]` authority, or null when the host fails
  /// accordkit's strict [isValidHost] allowlist (so userinfo, paths and other
  /// URL metacharacters can't smuggle an auth-bearing base URL onto another
  /// host). Loopback is allowed — a user may point at a self-hosted dev
  /// server; federation callers must reject it separately.
  static String? hostFromAuthority(String authority) {
    final colon = authority.lastIndexOf(':');
    final host =
        colon != -1 && int.tryParse(authority.substring(colon + 1)) != null
        ? authority.substring(0, colon)
        : authority;
    return isValidHost(host) ? host : null;
  }

  /// Builds an `https://host[:port]` base URL from a `host[:port]` authority.
  static String _baseUrlFor(String authority) => 'https://$authority';

  static Map<String, String>? _parseQuery(String query) {
    final out = <String, String>{};
    for (final pair in query.split('&')) {
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final key = _decodeComponent(pair.substring(0, eq));
      final value = _decodeComponent(pair.substring(eq + 1));
      if (key == null || value == null) return null;
      out[key] = value;
    }
    return out;
  }

  static String? _decodeComponent(String value) {
    try {
      return Uri.decodeQueryComponent(value);
    } on ArgumentError {
      return null;
    }
  }

  static bool _isAlphanumeric(String s) {
    if (s.isEmpty) return false;
    return RegExp(r'^[A-Za-z0-9]+$').hasMatch(s);
  }

  static String? _blankToNull(String? v) => (v == null || v.isEmpty) ? null : v;
}
