import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';

/// Selectable colour themes for the Accord client. Each preset maps to a
/// [BonfireThemeExtension] palette + a [Brightness]; the user may additionally
/// override the accent (primary) colour via settings.
enum AppThemePreset {
  dark('Dark'),
  midnight('Midnight'),
  light('Light'),
  nord('Nord'),
  monokai('Monokai'),
  solarized('Solarized');

  const AppThemePreset(this.label);

  final String label;

  static AppThemePreset fromName(String? name) => AppThemePreset.values
      .firstWhere((p) => p.name == name, orElse: () => AppThemePreset.dark);
}

/// The fixed palette for a preset, before any user accent override is applied.
///
/// Colours are ported from the reference daccord client's ThemeManager presets,
/// mapping its tokens onto this client's 9-colour palette:
/// background←nav_bg, foreground←panel_bg, darkGray←input_bg,
/// dirtyWhite←text_body, gray←text_muted, primary←accent, red←error,
/// green←success, yellow←warning.
const Map<AppThemePreset, BonfireThemeExtension> _palettes = {
  // Three layered surfaces, darkest to lightest: server rail (darkGray),
  // channel/member columns (foreground), chat pane (background).
  AppThemePreset.dark: BonfireThemeExtension(
    background: Color(0xFF313338),
    foreground: Color(0xFF2B2D31),
    dirtyWhite: Color(0xFFDBDEE1),
    gray: Color(0xFF949BA4),
    darkGray: Color(0xFF1E1F22),
    primary: Color(0xFF5865F2),
    red: Color(0xFFF23F43),
    green: Color(0xFF23A55A),
    yellow: Color(0xFFF0B232),
  ),
  // AMOLED variant of [dark]: pure-black base, same accent/text tokens.
  AppThemePreset.midnight: BonfireThemeExtension(
    background: Color(0xFF000000),
    foreground: Color(0xFF14161A),
    dirtyWhite: Color(0xFFD5D9DF),
    gray: Color(0xFF939BA3),
    darkGray: Color(0xFF000000),
    primary: Color(0xFF5764F1),
    red: Color(0xFFEC4245),
    green: Color(0xFF43B06D),
    yellow: Color(0xFFFFD833),
  ),
  AppThemePreset.light: BonfireThemeExtension(
    background: Color(0xFFE8EAED),
    foreground: Color(0xFFF4F4F7),
    // dirtyWhite is the high-emphasis text colour throughout the app, so on a
    // light surface it has to be dark.
    dirtyWhite: Color(0xFF2D3338),
    // Darkened from #6B707A, which sat at 4.12:1 on `background` — under the
    // 4.5:1 WCAG AA floor for the body/label text this token carries.
    gray: Color(0xFF5F646E),
    darkGray: Color(0xFFE0E2E5),
    primary: Color(0xFF5764F1),
    red: Color(0xFFD82D33),
    green: Color(0xFF2D9959),
    yellow: Color(0xFFE5BF00),
  ),
  AppThemePreset.nord: BonfireThemeExtension(
    background: Color(0xFF282C38),
    foreground: Color(0xFF2D3440),
    dirtyWhite: Color(0xFFD7DEE9),
    gray: Color(0xFF9DAABB),
    darkGray: Color(0xFF212730),
    primary: Color(0xFF81A0C1),
    red: Color(0xFFBE606A),
    green: Color(0xFFA2BD8B),
    yellow: Color(0xFFEBCA8A),
  ),
  AppThemePreset.monokai: BonfireThemeExtension(
    background: Color(0xFF21211B),
    foreground: Color(0xFF282820),
    dirtyWhite: Color(0xFFF8F8F1),
    gray: Color(0xFF99998C),
    darkGray: Color(0xFF1D1D16),
    primary: Color(0xFFA2D439),
    red: Color(0xFFFA5D5D),
    green: Color(0xFFA2D439),
    yellow: Color(0xFFE6DB74),
  ),
  AppThemePreset.solarized: BonfireThemeExtension(
    background: Color(0xFF00242D),
    foreground: Color(0xFF002B36),
    // Solarized base1/base0. Was base0/base01 (#839395/#647A83), which put muted
    // text at 3.33:1 and high-emphasis at 4.70:1 — muted failed WCAG AA outright
    // and high-emphasis had no margin. Shifting both one step lighter keeps the
    // palette authentic and clears 5:1.
    dirtyWhite: Color(0xFF93A1A1),
    gray: Color(0xFF839496),
    darkGray: Color(0xFF063642),
    primary: Color(0xFF258AD2),
    red: Color(0xFFDC312E),
    green: Color(0xFF859900),
    yellow: Color(0xFFB58800),
  ),
};

/// The default accent (primary) colour for a preset — used when the user has
/// not chosen a custom accent.
Color defaultAccentFor(AppThemePreset preset) => _palettes[preset]!.primary;

Brightness _brightnessFor(AppThemePreset preset) =>
    preset == AppThemePreset.light ? Brightness.light : Brightness.dark;

/// A readable foreground (text/icon) colour for content sitting on [background].
Color _onColor(Color background) =>
    background.computeLuminance() > 0.5 ? Colors.black : Colors.white;

/// Builds the [BonfireThemeExtension] for [preset], substituting [accent] for
/// the preset's default primary when provided.
BonfireThemeExtension paletteFor(AppThemePreset preset, {Color? accent}) {
  final base = _palettes[preset]!;
  return accent == null ? base : base.copyWith(primary: accent);
}

/// Colour emoji fonts appended after the platform's own text font chain.
/// Without them Windows picked Segoe UI Symbol for some emoji (drawn as grey
/// outlines or empty boxes) where Segoe UI Emoji has the colour glyph.
///
/// IMPORTANT: Never attach this list to a [TextStyle] whose `fontFamily` is
/// `null`. When `fontFamily` is unset, SkParagraph tries `fontFamilyFallback`
/// *before* the system text font, so emoji fonts that include ASCII digits
/// (`0`–`9`), `#`, `*`, and space (`U+0020`) — such as Noto Color Emoji on
/// Linux — hijack regular numbers and stretch word spacing across the app.
const kEmojiFontFallback = <String>[
  'Segoe UI Emoji',
  'Apple Color Emoji',
  'Noto Color Emoji',
];

/// Clean sans-serif fallbacks tried on Linux before [kEmojiFontFallback].
///
/// Flutter's Linux Helsinki fallback list includes `DejaVu Sans`, `Ubuntu`, and
/// `Liberation Sans`, which ship monochrome outline glyphs for classic Unicode
/// emoji (`U+1F600`–`U+1F643`, `❤️`, `🐱`, `❌`, etc.). Placing those before
/// [kEmojiFontFallback] causes emoji to render as grey outlines; placing
/// [kEmojiFontFallback] with no text font ahead of it lets `Noto Color Emoji`
/// hijack ASCII digits (`0`–`9`) and space (`U+0020`). Trying `Noto Sans` and
/// `sans-serif` first, then [kEmojiFontFallback], then the rest of Flutter's
/// Linux fallbacks gives crisp text/digits AND full-colour emoji.
const _kLinuxPrimaryTextFallbacks = <String>['Noto Sans', 'sans-serif'];

TextTheme _textTheme(BonfireThemeExtension palette, TextTheme base) {
  final high = palette.dirtyWhite;
  final medium = palette.gray;
  // Every slot is defined with an explicit colour and preserves the base
  // typography's platform fontFamily before appending kEmojiFontFallback.
  // ThemeData.copyWith replaces textTheme wholesale (it does NOT merge with the
  // base typography), so dropping the base fontFamily would promote
  // kEmojiFontFallback to the primary font, and dropping colours would fall
  // back to near-black text on dark surfaces. Metrics are kept tight (no
  // `height`) to match the original layout and avoid overflow.
  TextStyle s(
    TextStyle? baseSlot,
    double size,
    Color color, [
    FontWeight weight = FontWeight.w500,
  ]) {
    final platformFallbacks = baseSlot?.fontFamilyFallback;
    return TextStyle(
      fontFamily: baseSlot?.fontFamily,
      fontSize: size,
      fontWeight: weight,
      color: color,
      fontFamilyFallback: [
        if (platformFallbacks != null) ..._kLinuxPrimaryTextFallbacks,
        ...kEmojiFontFallback,
        ...?platformFallbacks,
      ],
    );
  }

  return TextTheme(
    displayLarge: s(base.displayLarge, 36, high),
    displayMedium: s(base.displayMedium, 20, high),
    displaySmall: s(base.displaySmall, 15, high),
    titleLarge: s(base.titleLarge, 36, high),
    titleMedium: s(base.titleMedium, 20, high),
    titleSmall: s(base.titleSmall, 15, high),
    headlineLarge: s(base.headlineLarge, 18, high),
    headlineMedium: s(base.headlineMedium, 16, high),
    headlineSmall: s(base.headlineSmall, 24, high),
    labelLarge: s(base.labelLarge, 15, medium),
    labelMedium: s(base.labelMedium, 12, medium),
    labelSmall: s(base.labelSmall, 12, medium),
    bodyLarge: s(base.bodyLarge, 15, high),
    bodyMedium: s(base.bodyMedium, 14, medium),
    bodySmall: s(base.bodySmall, 12, medium),
  );
}

/// Builds the [ThemeData] for [preset], applying an optional custom [accent].
ThemeData buildAppTheme(AppThemePreset preset, {Color? accent}) {
  final palette = paletteFor(preset, accent: accent);
  final brightness = _brightnessFor(preset);
  final base = brightness == Brightness.light
      ? ThemeData.light()
      : ThemeData.dark();
  return base.copyWith(
    scaffoldBackgroundColor: palette.background,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: palette.primary,
          brightness: brightness,
        ).copyWith(
          primary: palette.primary,
          // fromSeed derives onPrimary for its generated primary tone, not the
          // accent we force above — so a light accent (e.g. Nord, or a custom one)
          // would otherwise get light text. Pick the on-colour by luminance.
          onPrimary: _onColor(palette.primary),
          error: palette.red,
          onError: _onColor(palette.red),
          surface: palette.background,
        ),
    textTheme: _textTheme(palette, base.textTheme),
    extensions: [palette],
  );
}
