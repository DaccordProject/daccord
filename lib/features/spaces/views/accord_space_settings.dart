import 'dart:typed_data';
import 'package:bonfire/features/experiences/views/arcade.dart';

import 'package:bonfire/features/automod/views/automod_panel.dart';
import 'package:accordkit/accordkit.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/components/section_header.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/text_prompt_dialog.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/space_display.dart';
import 'package:bonfire/features/spaces/utils/space_media_cache.dart';
import 'package:bonfire/features/spaces/views/accord_audit_log.dart';
import 'package:bonfire/features/spaces/views/accord_space_settings_media.dart';
import 'package:bonfire/features/spaces/views/accord_ban_list.dart';
import 'package:bonfire/features/spaces/views/accord_emoji_management.dart';
import 'package:bonfire/features/spaces/views/accord_reports.dart';
import 'package:bonfire/features/spaces/views/accord_role_management.dart';
import 'package:bonfire/features/spaces/views/accord_soundboard.dart';
import 'package:bonfire/features/messaging/views/stickers.dart';
import 'package:bonfire/features/spaces/views/accord_transfer_ownership.dart';
import 'package:bonfire/features/spaces/views/accord_webhooks.dart';
import 'package:bonfire/features/spaces/views/welcome_screen.dart';
import 'package:bonfire/shared/components/escape_to_close.dart';
import 'package:bonfire/shared/components/image_crop_dialog.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

part 'accord_space_settings_form.dart';
part 'accord_space_settings_management.dart';
part 'accord_space_settings_layout.dart';

/// Opens the space settings screen for [spaceId]. Mirrors the client
/// [AccordSettingsScreen]: a full-screen route with section-grouped tiles.
/// Sections are permission-gated: the banner/overview editor needs
/// `manage_space`, the roles entry needs `manage_roles`, etc.
Future<void> showAccordSpaceSettings(
  BuildContext context, {
  required String spaceId,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => EscapeToClose(child: _SpaceSettings(spaceId: spaceId)),
    ),
  );
}

/// Space-level option presets, matching the reference client's space-settings
/// dialog. The right-hand value is the wire string sent to `spaces.update`.
const _verificationLevels = <({String label, String value})>[
  (label: 'None', value: 'none'),
  (label: 'Low', value: 'low'),
  (label: 'Medium', value: 'medium'),
  (label: 'High', value: 'high'),
];
const _notificationLevels = <({String label, String value})>[
  (label: 'All messages', value: 'all'),
  (label: 'Only @mentions', value: 'mentions'),
];
const _nsfwLevels = <({String label, String value})>[
  (label: 'Default', value: 'default'),
  (label: 'Moderate', value: 'moderate'),
  (label: 'Explicit', value: 'explicit'),
];
const _contentFilters = <({String label, String value})>[
  (label: 'Disabled', value: 'disabled'),
  (label: 'Members without roles', value: 'no_role'),
  (label: 'Everyone', value: 'everyone'),
];

class _SpaceSettings extends ConsumerStatefulWidget {
  const _SpaceSettings({required this.spaceId});

  final String spaceId;

  @override
  ConsumerState<_SpaceSettings> createState() => _SpaceSettingsState();
}

class _SpaceSettingsState extends ConsumerState<_SpaceSettings> {
  bool _busy = false;
  String? _error;

  // Draft state for the consolidated overview/settings form. Initialized from
  // the space the first time it's available (see [_ensureInitialized]) and
  // flushed in one `spaces.update` on Save.
  final TextEditingController _name = TextEditingController();
  final TextEditingController _description = TextEditingController();
  String _verification = 'none';
  String _notifications = 'all';
  String _nsfw = 'default';
  String _contentFilter = 'disabled';
  bool _public = false;
  bool _guestAccess = true;
  String? _rulesChannelId;
  String? _systemChannelId;
  Uint8List? _pendingIconBytes;
  Uint8List? _pendingBannerBytes;
  bool _bannerRemoved = false;
  bool _iconRemoved = false;
  bool _formInitialized = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  /// Seeds the draft form from [space] once. Channel pickers later reconcile
  /// against the loaded channel list, so an id that's no longer valid resets to
  /// "None".
  void _ensureInitialized(AccordSpace space) {
    if (_formInitialized) return;
    _formInitialized = true;
    _name.text = space.name;
    _description.text = space.description ?? '';
    _verification = space.verificationLevel;
    _notifications = space.defaultNotifications;
    _nsfw = space.nsfwLevel;
    _contentFilter = space.explicitContentFilter;
    _public = space.public;
    _guestAccess = space.allowGuestAccess;
    _rulesChannelId = space.rulesChannelId;
    _systemChannelId = space.systemChannelId;
  }

  AccordClient? get _client => ref.accordClient;

  Set<String> _perms() {
    final space = ref
        .read(spacesControllerProvider)
        ?.firstWhereOrNull((s) => s.id == widget.spaceId);
    return ref.readAccordPermissions(space, widget.spaceId);
  }

  Future<bool> _update(Map<String, dynamic> body, String failure) async {
    final client = _client;
    if (client == null || _busy) return false;
    final previous = ref
        .read(spacesControllerProvider)
        ?.firstWhereOrNull((s) => s.id == widget.spaceId);
    final cdnUrl = ref.readCdnUrl();
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await client.spaces.update(widget.spaceId, body);
    if (!mounted) return false;
    final space = result.data;
    if (result.ok && space is AccordSpace) {
      // A removal must also work with servers that omit cleared fields.
      if (body.containsKey('icon') && body['icon'] == null) space.icon = null;
      if (body.containsKey('banner') && body['banner'] == null) {
        space.banner = null;
      }
      await spaceMediaCache.invalidate(
        {
          if (body.containsKey('icon')) ...[
            if (previous != null)
              accordSpaceIconUrl(previous, cdnUrl, versioned: false),
            accordSpaceIconUrl(space, cdnUrl, versioned: false),
          ],
          if (body.containsKey('banner')) ...[
            if (previous != null)
              accordSpaceBannerUrl(previous, cdnUrl, versioned: false),
            accordSpaceBannerUrl(space, cdnUrl, versioned: false),
          ],
        }.whereType<String>(),
      );
      if (!mounted) return false;
      ref.read(spacesControllerProvider.notifier).upsertSpace(space);
      setState(() => _busy = false);
      return true;
    }
    setState(() {
      _busy = false;
      _error = result.ok ? failure : result.errorOr(failure);
    });
    return false;
  }

  Future<void> _pickBanner() async {
    final cropped = await pickAndCropImage(
      context,
      aspectRatio: 16 / 9,
      title: 'Crop banner',
      maxOutputDimension: 1024,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _pendingBannerBytes = cropped;
      _bannerRemoved = false;
    });
    if (await _update({
          'banner': AccordCDN.buildDataUri(cropped, 'banner.png'),
        }, 'Failed to update banner') &&
        mounted) {
      setState(() => _pendingBannerBytes = null);
    }
  }

  Future<void> _removeBanner() async {
    setState(() {
      _pendingBannerBytes = null;
      _bannerRemoved = true;
    });
    if (await _update({'banner': null}, 'Failed to remove banner') && mounted) {
      setState(() => _bannerRemoved = false);
    }
  }

  Future<void> _pickIcon() async {
    final cropped = await pickAndCropImage(
      context,
      aspectRatio: 1,
      circular: true,
      title: 'Crop icon',
      maxOutputDimension: 512,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _pendingIconBytes = cropped;
      _iconRemoved = false;
    });
  }

  void _markIconRemoved() {
    setState(() {
      _pendingIconBytes = null;
      _iconRemoved = true;
    });
  }

  /// Flushes the whole overview/settings form in one `spaces.update`. Icon is
  /// only sent when it was changed (uploaded or removed) this session.
  Future<void> _saveSettings() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Name is required');
      return;
    }
    final body = <String, dynamic>{
      'name': name,
      'description': _description.text.trim(),
      'verification_level': _verification,
      'default_notifications': _notifications,
      'nsfw_level': _nsfw,
      'explicit_content_filter': _contentFilter,
      'public': _public,
      'allow_guest_access': _guestAccess,
      'rules_channel_id': _rulesChannelId,
      'system_channel_id': _systemChannelId,
    };
    if (_pendingIconBytes != null) {
      body['icon'] = AccordCDN.buildDataUri(_pendingIconBytes!, 'icon.png');
    } else if (_iconRemoved) {
      body['icon'] = null;
    }
    if (_pendingBannerBytes != null) {
      body['banner'] = AccordCDN.buildDataUri(
        _pendingBannerBytes!,
        'banner.png',
      );
    } else if (_bannerRemoved) {
      body['banner'] = null;
    }
    if (await _update(body, 'Failed to save settings') && mounted) {
      setState(() {
        _pendingIconBytes = null;
        _iconRemoved = false;
        _pendingBannerBytes = null;
        _bannerRemoved = false;
      });
    }
  }

  /// Deletes the space after a typed confirmation (owner only). On success the
  /// dialog closes; the gateway `space.delete` event prunes the rail.
  Future<void> _deleteSpace(String spaceName) async {
    final client = _client;
    if (client == null) return;
    final confirmController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final canDelete = confirmController.text.trim() == spaceName.trim();
          return AlertDialog(
            title: const Text('Delete space'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'This permanently deletes "$spaceName" and all of its '
                  'channels and messages. This cannot be undone.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmController,
                  autofocus: true,
                  onChanged: (_) => setLocal(() {}),
                  decoration: InputDecoration(
                    labelText: 'Type the space name to confirm',
                    hintText: spaceName,
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                ),
                onPressed: canDelete ? () => Navigator.of(ctx).pop(true) : null,
                child: const Text('Delete'),
              ),
            ],
          );
        },
      ),
    );
    confirmController.dispose();
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await client.spaces.delete(widget.spaceId);
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _busy = false;
        _error = result.errorOr('Failed to delete space');
      });
      return;
    }
    ref.read(spacesControllerProvider.notifier).removeSpace(widget.spaceId);
    if (mounted) Navigator.of(context).pop();
  }

  /// Lets the user set or clear their own nickname in this space. Calls
  /// `members.update` with `{nickname: ...}` and mirrors the result into the
  /// member cache so every roster/message row picks it up immediately.
  Future<void> _editOwnNickname() async {
    final client = _client;
    final currentUserId = ref.readUserId();
    if (client == null || currentUserId == null) return;
    final members = ref.read(
      accordMembersControllerProvider(
        ref.readActiveServerKey() ?? '',
        widget.spaceId,
      ),
    );
    final me = members?[currentUserId];
    final initial = me?.nickname ?? '';
    final next = (await showTextPromptDialog(
      context,
      title: 'Change nickname',
      label: 'Nickname',
      hintText: 'Leave empty to reset to your display name',
      initial: initial,
      resetLabel: initial.isNotEmpty ? 'Reset' : null,
    ))?.trim();
    if (next == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await client.members.update(widget.spaceId, currentUserId, {
      'nickname': next.isEmpty ? null : next,
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.ok) {
      setState(() => _error = result.errorOr('Failed to update nickname'));
      return;
    }
    final updated = result.data;
    if (updated is AccordMember) {
      ref
          .read(
            accordMembersControllerProvider(
              ref.readActiveServerKey() ?? '',
              widget.spaceId,
            ).notifier,
          )
          .upsertMember(updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final space = ref.watch(
      spacesControllerProvider.select(
        (s) => s?.firstWhereOrNull((sp) => sp.id == widget.spaceId),
      ),
    );
    final cdnUrl = ref.watchCdnUrl();
    final perms = _perms();
    final canManageSpace = accordHasPermission(
      perms,
      AccordPermission.manageSpace,
    );
    final canManageRoles = accordHasPermission(
      perms,
      AccordPermission.manageRoles,
    );
    final canViewAuditLog = accordHasPermission(
      perms,
      AccordPermission.viewAuditLog,
    );
    final currentUserId = ref.watchUserId();
    final isOwner =
        space != null &&
        currentUserId != null &&
        space.ownerId == currentUserId;
    final canBanMembers = accordHasPermission(
      perms,
      AccordPermission.banMembers,
    );
    final canModerateMembers = accordHasPermission(
      perms,
      AccordPermission.moderateMembers,
    );
    final canManageEmojis = accordHasPermission(
      perms,
      AccordPermission.manageEmojis,
    );
    final canManageStickers = canManageEmojis || canManageSpace;
    final canUseSoundboard = accordHasPermission(
      perms,
      AccordPermission.useSoundboard,
    );
    final canManageSoundboard = accordHasPermission(
      perms,
      AccordPermission.manageSoundboard,
    );
    final canManageWebhooks = accordHasPermission(
      perms,
      AccordPermission.manageWebhooks,
    );
    final bannerUrl = space == null
        ? null
        : accordSpaceBannerUrl(space, cdnUrl);
    if (space != null) _ensureInitialized(space);
    final iconUrl = space == null ? null : accordSpaceIconUrl(space, cdnUrl);
    // Text channels usable as rules/system targets. Reconcile the drafted ids
    // against the live list so a stale id falls back to "None".
    final textChannels =
        (ref.watch(
                  accordChannelsControllerProvider(
                    ref.readActiveServerKey() ?? '',
                    widget.spaceId,
                  ),
                ) ??
                const <AccordChannel>[])
            .where((c) => c.type == 'text')
            .toList();
    final channelIds = textChannels.map((c) => c.id).toSet();
    final rulesValue = channelIds.contains(_rulesChannelId)
        ? _rulesChannelId
        : null;
    final systemValue = channelIds.contains(_systemChannelId)
        ? _systemChannelId
        : null;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.foreground,
        title: Text(space?.name ?? 'Space settings'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _AdaptiveSettingsBody(
        form: [
          _BannerSection(
            bannerUrl: _bannerRemoved ? null : bannerUrl,
            pendingBytes: _pendingBannerBytes,
            canManage: canManageSpace,
            busy: _busy,
            onPick: _pickBanner,
            onRemove: _removeBanner,
          ),
          if (canManageSpace) ...[
            const Divider(height: 24),
            _OverviewSection(
              nameController: _name,
              descriptionController: _description,
              iconUrl: iconUrl,
              pendingIconBytes: _pendingIconBytes,
              iconRemoved: _iconRemoved,
              busy: _busy,
              onPickIcon: _pickIcon,
              onRemoveIcon: _markIconRemoved,
            ),
            const Divider(height: 24),
            _ModerationSection(
              verification: _verification,
              notifications: _notifications,
              nsfw: _nsfw,
              contentFilter: _contentFilter,
              isPublic: _public,
              guestAccess: _guestAccess,
              busy: _busy,
              onVerificationChanged: (v) =>
                  setState(() => _verification = v ?? 'none'),
              onNotificationsChanged: (v) =>
                  setState(() => _notifications = v ?? 'all'),
              onNsfwChanged: (v) => setState(() => _nsfw = v ?? 'default'),
              onContentFilterChanged: (v) =>
                  setState(() => _contentFilter = v ?? 'disabled'),
              onPublicChanged: (v) => setState(() => _public = v),
              onGuestAccessChanged: (v) => setState(() => _guestAccess = v),
            ),
            const Divider(height: 24),
            _ChannelsSection(
              textChannels: textChannels,
              rulesValue: rulesValue,
              systemValue: systemValue,
              busy: _busy,
              onRulesChanged: (v) => setState(() => _rulesChannelId = v),
              onSystemChanged: (v) => setState(() => _systemChannelId = v),
            ),
            _SaveSettingsButton(busy: _busy, onSave: _saveSettings),
          ],
        ],
        actions: [
          _MembershipSection(onEditNickname: _editOwnNickname),
          if (canManageSpace && ref.watchActiveServerKey() != null)
            ListTile(
              leading: const Icon(Icons.sports_esports_outlined),
              title: const Text('Arcade'),
              subtitle: const Text(
                'Enable reviewed games and configure this space’s Arcade',
              ),
              onTap: () => showSpaceArcade(
                context,
                serverKey: ref.readActiveServerKey()!,
                spaceId: widget.spaceId,
                manage: true,
              ),
            ),
          if (accordHasPermission(perms, AccordPermission.manageSpace) ||
              accordHasPermission(perms, AccordPermission.moderateMembers))
            ListTile(
              leading: const Icon(Icons.shield_outlined),
              title: const Text('AutoMod'),
              subtitle: const Text('Attachment rules and moderation review'),
              onTap: () => showAutomodPanel(context, widget.spaceId),
            ),
          if (canManageSpace)
            ListTile(
              key: const Key('space-settings-welcome'),
              leading: const Icon(Icons.waving_hand_outlined),
              title: const Text('Welcome screen'),
              subtitle: const Text('Greet new members and point them around'),
              onTap: () =>
                  showWelcomeScreenEditor(context, spaceId: widget.spaceId),
            ),
          if (canManageRoles ||
              canViewAuditLog ||
              canBanMembers ||
              canModerateMembers ||
              canManageEmojis ||
              canManageStickers ||
              canUseSoundboard ||
              canManageWebhooks) ...[
            const Divider(height: 24),
            _ManagementSection(
              spaceId: widget.spaceId,
              canManageRoles: canManageRoles,
              canViewAuditLog: canViewAuditLog,
              canBanMembers: canBanMembers,
              canModerateMembers: canModerateMembers,
              canManageEmojis: canManageEmojis,
              canManageStickers: canManageStickers,
              canUseSoundboard: canUseSoundboard,
              canManageSoundboard: canManageSoundboard,
              canManageWebhooks: canManageWebhooks,
            ),
          ],
          if (isOwner) ...[
            const Divider(height: 24),
            _DangerZoneSection(
              spaceId: widget.spaceId,
              busy: _busy,
              onDeleteSpace: () => _deleteSpace(space.name),
            ),
          ],
        ],
        error: _error == null
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: InlineError(_error!, centered: false),
              ),
      ),
    );
  }
}
