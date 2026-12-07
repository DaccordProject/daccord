import 'package:flutter/material.dart';

part 'emoji_catalog_data.dart';

/// Standard unicode emoji categories shown in the picker (custom space emoji
/// and recently-used are handled separately by the picker UI).
enum EmojiCategory {
  smileys('Smileys', Icons.emoji_emotions_outlined),
  people('People', Icons.emoji_people_outlined),
  nature('Nature', Icons.pets_outlined),
  food('Food', Icons.restaurant_outlined),
  activities('Activities', Icons.sports_esports_outlined),
  travel('Travel', Icons.directions_car_filled_outlined),
  objects('Objects', Icons.lightbulb_outline),
  symbols('Symbols', Icons.emoji_symbols_outlined),
  flags('Flags', Icons.flag_outlined);

  const EmojiCategory(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// A single built-in unicode emoji and its searchable name.
class EmojiEntry {
  const EmojiEntry(
    this.char,
    this.name,
    this.category, [
    this.keywords = '',
    this.tones,
  ]);

  /// The unicode character (what gets inserted / reacted with).
  final String char;

  /// Canonical short name (e.g. `joy`), also used as the search key.
  final String name;

  final EmojiCategory category;

  /// Extra space-separated search terms.
  final String keywords;

  /// The five skin-tone variants (light → dark), for emoji that have them.
  final List<String>? tones;

  bool get hasTones => tones != null;

  /// The glyph for skin tone [tone] (0 = none, 1–5 = light → dark).
  String withTone(int tone) {
    final t = tones;
    if (t == null || tone < 1 || tone > t.length) return char;
    return t[tone - 1];
  }

  bool matches(String query) =>
      name.contains(query) || keywords.contains(query);
}

/// Every unicode emoji, in Unicode's own group order, grouped by category once
/// on first access so the picker grid avoids scanning [kEmojiCatalog] per frame.
final Map<EmojiCategory, List<EmojiEntry>> kEmojiByCategory = () {
  final grouped = <EmojiCategory, List<EmojiEntry>>{
    for (final c in EmojiCategory.values) c: <EmojiEntry>[],
  };
  for (final e in kEmojiCatalog) {
    grouped[e.category]!.add(e);
  }
  return Map<EmojiCategory, List<EmojiEntry>>.unmodifiable({
    for (final entry in grouped.entries)
      entry.key: List<EmojiEntry>.unmodifiable(entry.value),
  });
}();

/// Shortcode-name → unicode-char lookup, built once from [kEmojiCatalog].
final Map<String, String> _emojiByName = {
  for (final e in kEmojiCatalog) e.name: e.char,
};

/// Glyph (base or skin-toned) → catalog entry lookup, built once from
/// [kEmojiCatalog]. Also indexes variation-selector-stripped forms so toned
/// variants of VS16 base glyphs (e.g. `✌🏻` vs `✌️`) resolve accurately.
final Map<String, EmojiEntry> _emojiByGlyph = () {
  final map = <String, EmojiEntry>{};
  for (final e in kEmojiCatalog) {
    map[e.char] = e;
    final stripped = e.char.replaceAll('\uFE0F', '');
    if (stripped != e.char) map.putIfAbsent(stripped, () => e);
    final tones = e.tones;
    if (tones != null) {
      for (final t in tones) {
        map[t] = e;
        final strippedTone = t.replaceAll('\uFE0F', '');
        if (strippedTone != t) map.putIfAbsent(strippedTone, () => e);
      }
    }
  }
  return map;
}();

/// Looks up the catalog entry for a base or skin-toned unicode [glyph], or
/// null when it is not in [kEmojiCatalog].
EmojiEntry? findEmojiByGlyph(String glyph) {
  if (glyph.isEmpty) return null;
  return _emojiByGlyph[glyph] ??
      _emojiByGlyph[glyph.replaceAll('\uFE0F', '')];
}

/// A reaction emoji's identity: a [name] (unicode shortcode or custom-emoji
/// name) plus an optional custom-emoji [id].
typedef EmojiRef = ({String name, String? id});

/// Splits an emoji reference into its name and optional custom-emoji id.
///
/// Custom emoji travel as `name:id` (id a numeric snowflake) in REST tokens and
/// in gateway reaction echoes, while unicode emoji arrive as a bare glyph or
/// shortcode. Recovering the id lets the UI load the image instead of rendering
/// `name:id` as literal text. A trailing `:` (the colon-wrapped shortcode form
/// `:hamburger:`) or any non-numeric tail is left untouched as part of [name].
EmojiRef parseEmojiToken(String value) {
  final i = value.lastIndexOf(':');
  if (i > 0 && i < value.length - 1) {
    final id = value.substring(i + 1);
    if (id.codeUnits.every((c) => c >= 0x30 && c <= 0x39)) {
      return (name: value.substring(0, i), id: id);
    }
  }
  return (name: value, id: null);
}

/// Resolves a unicode-emoji reference to its glyph. [value] may already be the
/// glyph (returned as-is), a bare shortcode (`hamburger`), or a colon-wrapped
/// shortcode (`:hamburger:`). Falls back to [value] when the shortcode isn't in
/// the catalog. Custom (image) emoji are handled elsewhere, by id.
String resolveEmojiGlyph(String value) {
  if (value.isEmpty) return value;
  // Any non-ASCII rune means it's already an emoji glyph, not a shortcode.
  if (value.runes.any((r) => r > 0x7F)) return value;
  final key = value.replaceAll(':', '');
  return _emojiByName[key] ?? value;
}
