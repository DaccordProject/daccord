import '../utils/json_utils.dart';

int? _parseRgbColor(Object? value) {
  if (value is num && value.isFinite) {
    final color = value.toInt();
    if (color >= 0 && color <= 0xFFFFFF) {
      return color;
    }
  }
  return null;
}

/// The extras of a user's profile — pronouns and a two-colour theme — and,
/// when someone else's, the private [note] the signed-in user keeps about
/// them.
class AccordProfileExtras {
  const AccordProfileExtras({
    required this.userId,
    this.pronouns,
    this.themePrimary,
    this.themeAccent,
    this.note,
  });

  final String userId;
  final String? pronouns;

  /// Primary profile theme colour (`0xRRGGBB`), or null when unset.
  final int? themePrimary;

  /// Accent profile theme colour (`0xRRGGBB`), or null when unset.
  final int? themeAccent;

  /// Private per-viewer note about [userId], or null when unset / viewing self.
  final String? note;

  /// Whether at least one custom profile theme colour is set.
  bool get hasTheme => themePrimary != null || themeAccent != null;

  factory AccordProfileExtras.fromJson(Map<String, dynamic> d) =>
      AccordProfileExtras(
        userId: asString(d['user_id']),
        pronouns: asStringOrNull(d['pronouns']),
        themePrimary: _parseRgbColor(d['theme_primary']),
        themeAccent: _parseRgbColor(d['theme_accent']),
        note: asStringOrNull(d['note']),
      );

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'pronouns': pronouns,
        'theme_primary': themePrimary,
        'theme_accent': themeAccent,
        if (note != null) 'note': note,
      };
}
