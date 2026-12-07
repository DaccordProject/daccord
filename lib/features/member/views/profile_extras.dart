import 'dart:math' as math;

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/profile_extras.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Minimum WCAG AA contrast ratio for normal-sized text on themed surfaces.
const double kMinProfileContrast = 4.5;

/// A `0xRRGGBB` profile colour as an opaque [Color].
Color profileColor(int rgb) => Color(0xFF000000 | (rgb & 0xFFFFFF));

/// The colours offered for a profile theme (`0xRRGGBB`).
const List<int> profileThemePalette = [
  0x5865F2,
  0x57F287,
  0xFEE75C,
  0xEB459E,
  0xED4245,
  0xF47B67,
  0x3BA55C,
  0x1ABC9C,
  0x3498DB,
  0x9B59B6,
  0x2C2F33,
  0x99AAB5,
];

/// WCAG 2.1 contrast ratio between [a] and [b] (range 1.0 to 21.0).
double profileContrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

/// High-contrast foreground (`Colors.black` or `Colors.white`) for text/icons
/// drawn over [background], choosing whichever achieves the higher WCAG
/// contrast ratio (always >= 4.58:1).
Color profileOnColor(Color background) {
  final onLight = profileContrastRatio(Colors.black, background);
  final onDark = profileContrastRatio(Colors.white, background);
  return onLight >= onDark ? Colors.black : Colors.white;
}

/// High-contrast foreground (`Colors.black` or `Colors.white`) for content
/// rendered across a two-colour gradient from [start] to [end], maximising the
/// worst-case contrast across both stops.
Color profileOnGradient(Color start, Color end) {
  final minBlack = math.min(
    profileContrastRatio(Colors.black, start),
    profileContrastRatio(Colors.black, end),
  );
  final minWhite = math.min(
    profileContrastRatio(Colors.white, start),
    profileContrastRatio(Colors.white, end),
  );
  if (minBlack != minWhite) {
    return minBlack > minWhite ? Colors.black : Colors.white;
  }
  final avgBlack =
      profileContrastRatio(Colors.black, start) +
      profileContrastRatio(Colors.black, end);
  final avgWhite =
      profileContrastRatio(Colors.white, start) +
      profileContrastRatio(Colors.white, end);
  return avgBlack >= avgWhite ? Colors.black : Colors.white;
}

/// Returns [preferred] if it achieves WCAG AA contrast (>= 4.5:1) against
/// [surface]; otherwise returns a high-contrast dark or light ink colour.
Color profileForegroundColor(Color surface, {Color? preferred}) {
  if (preferred != null &&
      profileContrastRatio(preferred, surface) >= kMinProfileContrast) {
    return preferred;
  }
  const darkInk = Color(0xFF111318);
  const lightInk = Color(0xFFF5F7FA);
  final darkRatio = profileContrastRatio(darkInk, surface);
  final lightRatio = profileContrastRatio(lightInk, surface);
  final chosen = darkRatio >= lightRatio ? darkInk : lightInk;
  if (profileContrastRatio(chosen, surface) >= kMinProfileContrast) {
    return chosen;
  }
  return profileOnColor(surface);
}

/// Returns a secondary/muted foreground colour that still clears WCAG AA
/// contrast (>= 4.5:1) against [surface].
Color profileMutedForegroundColor(Color surface, {Color? preferred}) {
  if (preferred != null &&
      profileContrastRatio(preferred, surface) >= kMinProfileContrast) {
    return preferred;
  }
  final fg = profileForegroundColor(surface);
  for (final t in const [0.28, 0.20, 0.12, 0.06]) {
    final candidate = Color.lerp(fg, surface, t)!;
    if (profileContrastRatio(candidate, surface) >= kMinProfileContrast) {
      return candidate;
    }
  }
  return fg;
}

/// Ensures an optional role [nameColor] remains readable (>= 4.5:1) on
/// [surface], preserving its hue while adjusting lightness if needed.
Color? ensureReadableNameColor(Color? nameColor, Color surface) {
  if (nameColor == null) return null;
  if (profileContrastRatio(nameColor, surface) >= kMinProfileContrast) {
    return nameColor;
  }
  final hsl = HSLColor.fromColor(nameColor);
  final lighten = profileOnColor(surface) == Colors.white;
  for (var step = 1; step <= 16; step++) {
    final t = step / 16.0;
    final nextLightness = lighten
        ? hsl.lightness + (1.0 - hsl.lightness) * t
        : hsl.lightness * (1.0 - t);
    final candidate = hsl
        .withLightness(nextLightness.clamp(0.0, 1.0))
        .toColor();
    if (profileContrastRatio(candidate, surface) >= kMinProfileContrast) {
      return candidate;
    }
  }
  return profileForegroundColor(surface);
}

/// Resolved colours for a profile card with guaranteed WCAG AA contrast in both
/// light and dark themes even when custom profile theme colours are applied.
@immutable
class ProfileCardTheme {
  const ProfileCardTheme({
    required this.hasTheme,
    required this.surface,
    required this.foreground,
    required this.mutedForeground,
    required this.inputFill,
    required this.dividerColor,
    this.bandPrimary,
    this.bandAccent,
    this.bandOnColor,
    this.borderColor,
  });

  final bool hasTheme;
  final Color surface;
  final Color foreground;
  final Color mutedForeground;
  final Color inputFill;
  final Color dividerColor;
  final Color? bandPrimary;
  final Color? bandAccent;
  final Color? bandOnColor;
  final Color? borderColor;

  factory ProfileCardTheme.resolve({
    required AccordProfileExtras? extras,
    required Color baseSurface,
    required Brightness brightness,
    required BonfireThemeExtension colors,
  }) {
    if (extras == null || !extras.hasTheme) {
      return ProfileCardTheme(
        hasTheme: false,
        surface: baseSurface,
        foreground: profileForegroundColor(
          baseSurface,
          preferred: colors.dirtyWhite,
        ),
        mutedForeground: profileMutedForegroundColor(
          baseSurface,
          preferred: colors.gray,
        ),
        inputFill: colors.darkGray,
        dividerColor: colors.background,
      );
    }
    final primary = profileColor(extras.themePrimary ?? extras.themeAccent!);
    final accent = profileColor(extras.themeAccent ?? extras.themePrimary!);
    final isDark = brightness == Brightness.dark;
    final tintStrength = isDark ? 0.18 : 0.14;
    final surface = Color.lerp(baseSurface, primary, tintStrength)!;
    final foreground = profileForegroundColor(
      surface,
      preferred: colors.dirtyWhite,
    );
    final mutedForeground = profileMutedForegroundColor(
      surface,
      preferred: colors.gray,
    );
    final inputFill = Color.lerp(
      surface,
      isDark ? Colors.black : Colors.white,
      0.18,
    )!;
    return ProfileCardTheme(
      hasTheme: true,
      surface: surface,
      foreground: foreground,
      mutedForeground: mutedForeground,
      inputFill: inputFill,
      dividerColor: foreground.withValues(alpha: 0.14),
      bandPrimary: primary,
      bandAccent: accent,
      bandOnColor: profileOnGradient(primary, accent),
      borderColor: accent.withValues(alpha: isDark ? 0.55 : 0.45),
    );
  }
}

/// The gradient band at the top of a profile card in the user's theme
/// colours (nothing when they haven't picked any).
class ProfileThemeBand extends ConsumerWidget {
  const ProfileThemeBand({
    super.key,
    required this.serverKey,
    required this.userId,
  });

  final String serverKey;
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extras = ref
        .watch(profileExtrasProvider(serverKey, userId))
        .asData
        ?.value;
    if (extras == null || !extras.hasTheme) return const SizedBox.shrink();
    final primary = profileColor(extras.themePrimary ?? extras.themeAccent!);
    final accent = profileColor(extras.themeAccent ?? extras.themePrimary!);
    final height = shouldUseDesktopLayout(context) ? 60.0 : 52.0;
    return Container(
      key: const Key('profile-theme-band'),
      height: height,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: LinearGradient(colors: [primary, accent]),
      ),
    );
  }
}

/// Live preview of a two-colour profile theme in the Edit Profile dialog, with
/// high-contrast text computed over the selected gradient.
class ProfileThemePreview extends StatelessWidget {
  const ProfileThemePreview({
    super.key,
    required this.themePrimary,
    required this.themeAccent,
  });

  final int? themePrimary;
  final int? themeAccent;

  @override
  Widget build(BuildContext context) {
    if (themePrimary == null && themeAccent == null) {
      return const SizedBox.shrink();
    }
    final primary = profileColor(themePrimary ?? themeAccent!);
    final accent = profileColor(themeAccent ?? themePrimary!);
    final onBand = profileOnGradient(primary, accent);
    return Container(
      key: const Key('profile-theme-preview'),
      height: 44,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: LinearGradient(colors: [primary, accent]),
      ),
      child: Row(
        children: [
          Icon(Icons.palette_outlined, size: 16, color: onBand),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Profile theme preview',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: onBand,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pronouns, about me and — on someone else's card, outside streamer mode —
/// the private note we keep about them.
class ProfileExtrasSection extends ConsumerStatefulWidget {
  const ProfileExtrasSection({
    super.key,
    required this.serverKey,
    required this.userId,
    required this.isSelf,
    this.bio,
    this.cardTheme,
  });

  final String serverKey;
  final String userId;
  final bool isSelf;
  final String? bio;

  /// Optional pre-resolved [ProfileCardTheme] from the enclosing popout; when
  /// omitted, one is resolved from the current theme and loaded extras.
  final ProfileCardTheme? cardTheme;

  @override
  ConsumerState<ProfileExtrasSection> createState() =>
      _ProfileExtrasSectionState();
}

class _ProfileExtrasSectionState extends ConsumerState<ProfileExtrasSection> {
  final _note = TextEditingController();
  final _noteFocus = FocusNode();
  String? _savedNote;

  @override
  void initState() {
    super.initState();
    _noteFocus.addListener(() {
      if (!_noteFocus.hasFocus) _saveNote();
    });
  }

  @override
  void didUpdateWidget(covariant ProfileExtrasSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget.serverKey != widget.serverKey) {
      _savedNote = null;
      _note.clear();
    }
  }

  @override
  void dispose() {
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  AccordClient? _resolveClient() {
    final auth = ref.read(accordAuthProvider);
    if (auth is AccordAuthLoggedIn &&
        (widget.serverKey.isEmpty || auth.session.key == widget.serverKey)) {
      return auth.client;
    }
    if (widget.serverKey.isNotEmpty) {
      return ref
          .read(accordAuthProvider.notifier)
          .clientForKey(widget.serverKey);
    }
    return null;
  }

  Future<void> _saveNote() async {
    final note = _note.text.trim();
    if (note == (_savedNote ?? '')) return;
    final client = _resolveClient();
    if (client == null) return;
    final result = await client.profiles.setNote(widget.userId, note);
    if (!mounted) return;
    if (result.ok) {
      _savedNote = note;
      ref.invalidate(profileExtrasProvider(widget.serverKey, widget.userId));
    } else {
      showInfoSnack(context, result.errorMessageOr('Could not save the note'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    final extras = ref
        .watch(profileExtrasProvider(widget.serverKey, widget.userId))
        .asData
        ?.value;
    final streamer = ref.watch(
      settingsControllerProvider.select((s) => s.streamerMode),
    );
    if (extras != null && _savedNote == null && !_noteFocus.hasFocus) {
      _savedNote = extras.note ?? '';
      _note.text = _savedNote!;
    }
    final resolvedTheme =
        widget.cardTheme ??
        ProfileCardTheme.resolve(
          extras: extras,
          baseSurface: colors.foreground,
          brightness: theme.brightness,
          colors: colors,
        );
    final label = theme.textTheme.labelSmall!.copyWith(
      color: resolvedTheme.mutedForeground,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.5,
    );
    final bodyStyle = theme.textTheme.bodyMedium!.copyWith(
      color: resolvedTheme.foreground,
    );
    final noteTextColor = profileForegroundColor(
      resolvedTheme.inputFill,
      preferred: resolvedTheme.foreground,
    );
    final noteHintColor = profileMutedForegroundColor(
      resolvedTheme.inputFill,
      preferred: resolvedTheme.mutedForeground,
    );
    final pronouns = extras?.pronouns?.trim();
    final bio = widget.bio?.trim();
    return Column(
      key: const Key('profile-extras'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pronouns != null && pronouns.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('PRONOUNS', style: label),
          const SizedBox(height: 2),
          Text(pronouns, style: bodyStyle),
        ],
        if (bio != null && bio.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('ABOUT ME', style: label),
          const SizedBox(height: 2),
          Text(bio, style: bodyStyle),
        ],
        if (!widget.isSelf && extras != null && !streamer) ...[
          const SizedBox(height: 12),
          Text('NOTE', style: label),
          const SizedBox(height: 4),
          TextField(
            key: const Key('profile-note'),
            controller: _note,
            focusNode: _noteFocus,
            maxLength: 256,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.done,
            style: theme.textTheme.bodyMedium!.copyWith(color: noteTextColor),
            onSubmitted: (_) => _saveNote(),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: resolvedTheme.inputFill,
              hintText: 'Click to add a note (only you see it)',
              hintStyle: theme.textTheme.bodySmall!.copyWith(
                color: noteHintColor,
              ),
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A persistent purple banner while streamer mode is enabled, with a one-tap
/// action to turn it off. Adapts its copy and padding for desktop vs mobile.
class StreamerModeBar extends ConsumerWidget {
  const StreamerModeBar({super.key, this.safeTop = false});

  /// Whether to inset below the OS status bar (used when mounted at the top of
  /// the home screen above mobile chrome).
  final bool safeTop;

  static const Color _barColor = Color(0xFF593695);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(
      settingsControllerProvider.select((s) => s.streamerMode),
    );
    if (!on) return const SizedBox.shrink();
    final isDesktop = shouldUseDesktopLayout(context);
    final fg = profileOnColor(_barColor);
    final content = InkWell(
      onTap: () => ref
          .read(settingsControllerProvider.notifier)
          .setStreamerMode(false),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isDesktop ? 16 : 12,
          vertical: isDesktop ? 7 : 6,
        ),
        child: Row(
          children: [
            Icon(Icons.videocam, size: 16, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isDesktop
                    ? 'Streamer mode is on — notes, invite codes and '
                          'notifications are hidden'
                    : 'Streamer mode is on',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: fg, fontSize: isDesktop ? 13 : 12),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Turn off',
              style: TextStyle(
                color: fg,
                fontSize: isDesktop ? 13 : 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
    return Material(
      key: const Key('streamer-mode-bar'),
      color: _barColor,
      child: safeTop ? SafeArea(bottom: false, child: content) : content,
    );
  }
}
