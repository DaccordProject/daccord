import 'package:bonfire/shared/utils/client_access.dart';
import 'dart:typed_data';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/responsive_dialog.dart';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/controllers/profile_extras.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/member/views/profile_extras.dart'
    show
        ProfileThemePreview,
        profileColor,
        profileOnColor,
        profileThemePalette;
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/components/color_swatch_chip.dart';
import 'package:bonfire/shared/components/image_crop_dialog.dart';
import 'package:bonfire/shared/components/ticker_aware_circle_avatar.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Opens the self-profile editor (display name, bio, avatar). Mirrors the
/// reference client's editable profile card. Calls `users.updateMe` and
/// updates the global user cache so the change is visible everywhere the
/// current user is rendered.
///
/// [serverKey] targets a specific server connection's account — its own
/// display name / bio / avatar on that instance (a *per-server* profile). When
/// null the active connection is used.
Future<void> showAccordProfileEdit(BuildContext context, {String? serverKey}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ProfileEdit(serverKey: serverKey),
  );
}

class _ProfileEdit extends ConsumerStatefulWidget {
  const _ProfileEdit({this.serverKey});

  /// The server connection to edit, or null for the active connection.
  final String? serverKey;

  @override
  ConsumerState<_ProfileEdit> createState() => _ProfileEditState();
}

class _ProfileEditState extends ConsumerState<_ProfileEdit> {
  final _displayName = TextEditingController();
  final _bio = TextEditingController();
  final _pronouns = TextEditingController();

  /// Profile theme colours (`0xRRGGBB`), null when unset.
  int? _themePrimary;
  int? _themeAccent;
  bool _extrasLoaded = false;
  bool _busy = false;
  bool _loaded = false;
  String? _error;

  /// Bytes of a freshly-picked avatar awaiting save. When non-null, save uses
  /// it as a data URI; otherwise the current server-side avatar is unchanged.
  Uint8List? _newAvatarBytes;

  /// The chosen imageless-avatar background color (stored as the user's
  /// `accent_color`). `null` means "transparent" — the avatar falls back to the
  /// deterministic [accordAvatarColor] derived from the user ID.
  int? _accentColor;

  /// The profile loaded from the targeted server (drives the avatar preview).
  AccordUser? _loadedUser;

  /// The targeted connection (the named server, or the active one).
  AccordConnection? get _conn {
    final connections = ref.read(connectionsControllerProvider);
    return connections.connectionFor(widget.serverKey ?? connections.activeKey);
  }

  /// Whether the edited connection is the active one (gates cache propagation,
  /// which is keyed to the active server's user/member caches).
  bool get _isActiveServer {
    final activeKey = ref.read(connectionsControllerProvider).activeKey;
    return widget.serverKey == null || widget.serverKey == activeKey;
  }

  AccordClient? get _client => widget.serverKey == null
      ? ref.accordClient
      : ref.read(accordAuthProvider.notifier).clientForKey(widget.serverKey!);

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void dispose() {
    _displayName.dispose();
    _bio.dispose();
    _pronouns.dispose();
    super.dispose();
  }

  /// Pulls the current profile via `users.getMe` (the cached session only
  /// carries name+avatar, not bio). Falls back to whatever the cache holds.
  Future<void> _loadInitial() async {
    final client = _client;
    if (client == null) return;
    final session = _conn?.session;
    if (session != null) {
      _displayName.text = session.username;
    }
    final result = await client.users.getMe();
    final extras = await client.profiles.get('@me');
    if (!mounted) return;
    final mine = extras.data;
    if (extras.ok && mine is AccordProfileExtras) {
      _pronouns.text = mine.pronouns ?? '';
      _themePrimary = mine.themePrimary;
      _themeAccent = mine.themeAccent;
      _extrasLoaded = true;
    }
    final data = result.data;
    if (result.ok && data is AccordUser) {
      _displayName.text = data.displayName ?? data.username;
      _bio.text = data.bio ?? '';
      final accent = data.accentColor;
      if (accent is int && accent > 0) {
        _accentColor = 0xFF000000 | (accent & 0xFFFFFF);
      }
      _loadedUser = data;
      // Only seed the shared user cache when editing the active server (the
      // cache belongs to it); a background server's user shouldn't leak in.
      if (_isActiveServer) {
        ref
            .read(
              accordUsersControllerProvider(
                ref.readActiveServerKey() ?? '',
              ).notifier,
            )
            .upsert(data);
      }
    }
    setState(() => _loaded = true);
  }

  Future<void> _pickAvatar() async {
    final cropped = await pickAndCropImage(
      context,
      aspectRatio: 1,
      circular: true,
      title: 'Crop avatar',
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _newAvatarBytes = cropped;
      // An uploaded image hides the colored fallback, so reset the picker to
      // transparent — the chosen color only applies to imageless avatars.
      _accentColor = null;
    });
  }

  Future<void> _save() async {
    final client = _client;
    if (client == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = <String, dynamic>{
      'display_name': _displayName.text.trim(),
      'bio': _bio.text.trim(),
      // null clears the accent server-side, falling back to the auto color.
      'accent_color': _accentColor == null ? null : (_accentColor! & 0xFFFFFF),
    };
    final avatarBytes = _newAvatarBytes;
    if (avatarBytes != null) {
      body['avatar'] = AccordCDN.buildDataUri(avatarBytes, 'avatar.png');
    }
    final result = await client.users.updateMe(body);
    if (!mounted) return;
    if (result.ok && _extrasLoaded) {
      final pronouns = _pronouns.text.trim();
      final extras = await client.profiles.updateMine({
        'pronouns': pronouns.isEmpty ? null : pronouns,
        'theme_primary': _themePrimary,
        'theme_accent': _themeAccent,
      });
      if (!mounted) return;
      if (!extras.ok) {
        setState(() {
          _busy = false;
          _error = extras.errorOr('Failed to save pronouns and theme');
        });
        return;
      }
      final updatedUser = result.data is AccordUser
          ? (result.data as AccordUser).id
          : _conn?.session.userId;
      if (updatedUser != null && updatedUser.isNotEmpty) {
        final targetKey =
            widget.serverKey ?? ref.readActiveServerKey() ?? '';
        ref.invalidate(profileExtrasProvider(targetKey, updatedUser));
        if (_isActiveServer && targetKey.isNotEmpty) {
          ref.invalidate(profileExtrasProvider('', updatedUser));
        }
      }
    }
    setState(() => _busy = false);
    if (!result.ok) {
      setState(() => _error = result.errorOr('Failed to save profile'));
      return;
    }
    final updated = result.data;
    // Only propagate to the shared user/member caches when editing the active
    // server — those caches belong to it. A per-server edit of a background
    // connection just persists server-side and takes effect when it's active.
    if (updated is AccordUser && _isActiveServer) {
      ref
          .read(
            accordUsersControllerProvider(
              ref.readActiveServerKey() ?? '',
            ).notifier,
          )
          .upsert(updated);
      // The member caches hold their own AccordUser per member; propagate the
      // change so message authors and the roster update, not just surfaces that
      // read the global user cache.
      for (final key in activeMemberSpaces) {
        if (key.serverKey != ref.readActiveServerKey()) continue;
        ref
            .read(
              accordMembersControllerProvider(
                key.serverKey,
                key.spaceId,
              ).notifier,
            )
            .applyUserUpdate(updated);
      }
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    // Rebuild on connection changes so the resolved session stays current.
    ref.watch(connectionsControllerProvider);
    final session = _conn?.session;
    // Prefer the profile loaded from the targeted server; fall back to the
    // active user cache when editing the active server.
    final me =
        _loadedUser ??
        (_isActiveServer && session != null
            ? ref.watch(
                accordUsersControllerProvider(
                  ref.readActiveServerKey() ?? '',
                ).select((m) => m[session.userId]),
              )
            : null);
    final avatarUrl = me == null
        ? null
        : accordAvatarUrl(me, session?.server.cdnUrl);
    final previewBg = _accentColor != null
        ? Color(_accentColor!)
        : accordIdColor(session?.userId ?? '');
    final serverName = widget.serverKey == null
        ? null
        : (session?.server.name ?? session?.server.baseUrl);

    final isDesktop = shouldUseDesktopLayout(context);

    return Dialog(
      child: ConstrainedBox(
        constraints: dialogConstraints(
          context,
          maxWidth: isDesktop ? 500 : 460,
          maxHeight: 680,
        ),
        child: Padding(
          padding: EdgeInsets.all(isDesktop ? 20 : 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.person_outline,
                    size: 18,
                    color: colors.dirtyWhite,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      serverName == null
                          ? 'Edit profile'
                          : 'Edit profile · $serverName',
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!_loaded)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: LoadingView(),
                )
              else ...[
                // Scroll only the form fields so Cancel/Save remain anchored
                // and reachable on short or narrow viewports.
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Stack(
                            children: [
                              TickerAwareCircleAvatar(
                                radius: 40,
                                backgroundColor: previewBg,
                                foregroundImage: _newAvatarBytes != null
                                    ? MemoryImage(_newAvatarBytes!)
                                    : (avatarUrl != null
                                          ? CachedNetworkImageProvider(
                                              avatarUrl,
                                            )
                                          : null),
                                child:
                                    (_newAvatarBytes == null &&
                                        avatarUrl == null)
                                    ? Text(
                                        accordInitial(session?.username),
                                        style: TextStyle(
                                          fontSize: 24,
                                          color: accordOnColor(previewBg),
                                        ),
                                      )
                                    : null,
                              ),
                              Positioned(
                                right: -4,
                                bottom: -4,
                                child: IconButton(
                                  tooltip: 'Change avatar',
                                  onPressed: _busy ? null : _pickAvatar,
                                  icon: const Icon(Icons.camera_alt, size: 18),
                                  style: IconButton.styleFrom(
                                    backgroundColor: colors.darkGray,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _displayName,
                          enabled: !_busy,
                          decoration: const InputDecoration(
                            labelText: 'Display name',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _bio,
                          enabled: !_busy,
                          minLines: 3,
                          maxLines: 6,
                          decoration: const InputDecoration(
                            labelText: 'Bio',
                            hintText: 'A short bio shown on your profile',
                          ),
                        ),
                        if (_extrasLoaded) ...[
                          const SizedBox(height: 12),
                          TextField(
                            key: const Key('profile-pronouns'),
                            controller: _pronouns,
                            enabled: !_busy,
                            maxLength: 40,
                            decoration: const InputDecoration(
                              labelText: 'Pronouns',
                              hintText: 'e.g. she/her, they/them',
                            ),
                          ),
                          ProfileThemePreview(
                            themePrimary: _themePrimary,
                            themeAccent: _themeAccent,
                          ),
                          _ThemeColorRow(
                            label: 'Profile theme — main colour',
                            value: _themePrimary,
                            enabled: !_busy,
                            onChanged: (c) => setState(() => _themePrimary = c),
                          ),
                          _ThemeColorRow(
                            label: 'Profile theme — accent colour',
                            value: _themeAccent,
                            enabled: !_busy,
                            onChanged: (c) => setState(() => _themeAccent = c),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Avatar background',
                            style: theme.textTheme.bodySmall!.copyWith(
                              color: colors.dirtyWhite,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ColorSwatchChip(
                              color: accordIdColor(session?.userId ?? ''),
                              selected: _accentColor == null,
                              transparent: true,
                              label: 'Transparent (auto)',
                              onTap: _busy
                                  ? null
                                  : () => setState(() => _accentColor = null),
                            ),
                            for (final (argb, _) in avatarColorPalette)
                              ColorSwatchChip(
                                color: Color(argb),
                                selected: _accentColor == argb,
                                label: null,
                                onTap: _busy
                                    ? null
                                    : () => setState(() => _accentColor = argb),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  InlineError(_error!, centered: false),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).maybePop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _busy ? null : _save,
                      child: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Save'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A row of profile theme colour swatches, plus "none", with WCAG-contrasted
/// check icons so light swatches remain readable in both light and dark themes.
class _ThemeColorRow extends StatelessWidget {
  const _ThemeColorRow({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int? value;
  final bool enabled;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall!.copyWith(color: colors.dirtyWhite),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ColorSwatchChip(
                color: colors.darkGray,
                selected: value == null,
                size: 28,
                borderWidth: 2,
                icon: value == null ? Icons.check : Icons.block,
                iconColor: colors.gray,
                iconSize: 15,
                label: 'None',
                onTap: enabled ? () => onChanged(null) : null,
              ),
              for (final color in profileThemePalette)
                ColorSwatchChip(
                  color: profileColor(color),
                  selected: value == color,
                  size: 28,
                  borderWidth: 2,
                  iconSize: 15,
                  iconColor: profileOnColor(profileColor(color)),
                  onTap: enabled ? () => onChanged(color) : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
