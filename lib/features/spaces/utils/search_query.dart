/// A search box query split into its free text and structured `key:value`
/// filters (`from:`, `in:`, `before:`, `after:`, and `pinned:`).
///
/// Filter values are kept raw here; the search view resolves member and channel
/// names to server IDs before querying the API.
class ParsedSearchQuery {
  const ParsedSearchQuery({
    required this.text,
    this.from,
    this.inChannel,
    this.before,
    this.after,
    this.pinned,
  });

  final String text;

  /// `from:@name` / `from:name`, with any single leading `@` stripped.
  final String? from;

  /// `in:#name` / `in:name`, with any single leading `#` stripped.
  final String? inChannel;

  /// `before:YYYY-MM-DD` and `after:YYYY-MM-DD`, validated as calendar dates.
  final String? before;
  final String? after;

  /// `pinned:true` / `pinned:false`.
  final bool? pinned;

  bool get hasFilters =>
      from != null ||
      inChannel != null ||
      before != null ||
      after != null ||
      pinned != null;

  bool get isEmpty => text.isEmpty && !hasFilters;
}

final _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

bool _isValidIsoDate(String value) {
  if (!_isoDatePattern.hasMatch(value)) return false;
  final parts = value.split('-');
  final year = int.parse(parts[0]);
  final month = int.parse(parts[1]);
  final day = int.parse(parts[2]);
  if (month < 1 || month > 12 || day < 1 || day > 31) return false;
  final dt = DateTime.utc(year, month, day);
  return dt.year == year && dt.month == month && dt.day == day;
}

/// Parses [raw] into its free-text terms and recognized structured filters.
///
/// Unrecognized keys, trailing colons, empty prefixes (`from:@`, `in:#`),
/// invalid calendar dates, and invalid booleans are left in [ParsedSearchQuery.text].
ParsedSearchQuery parseSearchQuery(String raw) {
  String? from;
  String? inChannel;
  String? before;
  String? after;
  bool? pinned;
  final words = <String>[];

  for (final token in raw.trim().split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    final colon = token.indexOf(':');
    if (colon <= 0 || colon == token.length - 1) {
      words.add(token);
      continue;
    }
    final key = token.substring(0, colon).toLowerCase();
    final value = token.substring(colon + 1);
    switch (key) {
      case 'from':
        final stripped = value.startsWith('@') ? value.substring(1) : value;
        if (stripped.isEmpty) {
          words.add(token);
        } else {
          from = stripped;
        }
      case 'in':
        final stripped = value.startsWith('#') ? value.substring(1) : value;
        if (stripped.isEmpty) {
          words.add(token);
        } else {
          inChannel = stripped;
        }
      case 'before' when _isValidIsoDate(value):
        before = value;
      case 'after' when _isValidIsoDate(value):
        after = value;
      case 'pinned':
        final lower = value.toLowerCase();
        if (lower == 'true' || lower == 'false') {
          pinned = lower == 'true';
        } else {
          words.add(token);
        }
      default:
        words.add(token);
    }
  }

  return ParsedSearchQuery(
    text: words.join(' '),
    from: from,
    inChannel: inChannel,
    before: before,
    after: after,
    pinned: pinned,
  );
}
