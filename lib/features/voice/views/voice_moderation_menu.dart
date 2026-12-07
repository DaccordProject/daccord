import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/spaces/controllers/role_preview.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/views/stage_view.dart';
import 'package:bonfire/features/voice/views/user_volume_menu.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Open and close duration for the anchored desktop moderation popup menu,
/// matching [showAccordContextMenu].
const _kAnchoredMenuDuration = Duration(milliseconds: 200);

/// The voice moderation actions a member's permissions and role hierarchy
/// allow.
@immutable
class VoiceModerationRights {
  const VoiceModerationRights({
    this.mute = false,
    this.deafen = false,
    this.move = false,
  });

  factory VoiceModerationRights.from(Set<String> permissions) =>
      VoiceModerationRights(
        mute: accordHasPermission(permissions, AccordPermission.muteMembers),
        deafen: accordHasPermission(
          permissions,
          AccordPermission.deafenMembers,
        ),
        move: accordHasPermission(permissions, AccordPermission.moveMembers),
      );

  static const none = VoiceModerationRights();

  /// Server mute / unmute.
  final bool mute;

  /// Server deafen / undeafen.
  final bool deafen;

  /// Move to another voice channel, and disconnect.
  final bool move;

  bool get any => mute || deafen || move;
}

/// Resolves voice moderation rights for [currentUserId] in [space], optionally
/// applying [channel] permission overwrites and enforcing role hierarchy
/// against [targetUserId].
VoiceModerationRights resolveVoiceModerationRights({
  required AccordSpace? space,
  required AccordMember? selfMember,
  required AccordMember? targetMember,
  required String currentUserId,
  String? targetUserId,
  AccordChannel? channel,
  bool currentUserIsAdmin = false,
  String? previewRoleId,
}) {
  if (space == null) return VoiceModerationRights.none;
  final roles = space.roles;
  if (targetUserId != null &&
      !accordCanModerateMember(
        space: space,
        selfMember: selfMember,
        targetMember: targetMember,
        roles: roles,
        currentUserId: currentUserId,
        targetUserId: targetUserId,
        currentUserIsAdmin: currentUserIsAdmin,
        previewRoleId: previewRoleId,
      )) {
    return VoiceModerationRights.none;
  }

  var perms = accordEffectivePermissions(
    space: space,
    selfMember: selfMember,
    roles: roles,
    currentUserId: currentUserId,
    currentUserIsAdmin: currentUserIsAdmin,
    previewRoleId: previewRoleId,
  );

  if (channel != null && channel.permissionOverwrites.isNotEmpty) {
    final everyoneRoleId =
        roles.firstWhereOrNull((r) => r.position == 0)?.id ?? '';
    final memberRoleIds = previewRoleId != null
        ? <String>{previewRoleId}
        : (selfMember?.roles.toSet() ?? const <String>{});
    perms = accordEffectiveChannelPermissions(
      permissions: perms,
      channel: channel,
      everyoneRoleId: everyoneRoleId,
      memberRoleIds: memberRoleIds,
      currentUserId: currentUserId,
    );
  }

  return VoiceModerationRights.from(perms);
}

/// Snapshot of the inputs needed to evaluate per-participant voice moderation
/// rights once per widget build (instead of watching providers inside a loop).
@immutable
class VoiceModerationContext {
  const VoiceModerationContext({
    required this.space,
    required this.members,
    required this.channel,
    required this.currentUserId,
    required this.currentUserIsAdmin,
    required this.previewRoleId,
  });

  static const empty = VoiceModerationContext(
    space: null,
    members: null,
    channel: null,
    currentUserId: '',
    currentUserIsAdmin: false,
    previewRoleId: null,
  );

  final AccordSpace? space;
  final Map<String, AccordMember>? members;
  final AccordChannel? channel;
  final String currentUserId;
  final bool currentUserIsAdmin;
  final String? previewRoleId;

  /// Effective rights for moderating [targetUserId] (or space/channel-wide
  /// rights when [targetUserId] is omitted).
  VoiceModerationRights rightsFor([String? targetUserId]) =>
      resolveVoiceModerationRights(
        space: space,
        selfMember: currentUserId.isEmpty ? null : members?[currentUserId],
        targetMember: targetUserId == null ? null : members?[targetUserId],
        currentUserId: currentUserId,
        targetUserId: targetUserId,
        channel: channel,
        currentUserIsAdmin: currentUserIsAdmin,
        previewRoleId: previewRoleId,
      );
}

/// Watches the inputs needed to compute voice moderation rights in [spaceId]
/// (and optionally [channelId]).
VoiceModerationContext watchVoiceModerationContext(
  WidgetRef ref,
  String? spaceId, {
  String? channelId,
}) {
  if (spaceId == null) return VoiceModerationContext.empty;
  final space = ref.watch(
    spacesControllerProvider.select(
      (spaces) => spaces?.firstWhereOrNull((s) => s.id == spaceId),
    ),
  );
  final serverKey = ref.watchActiveServerKey() ?? '';
  final currentUserId = ref.watchUserId() ?? '';
  final currentUserIsAdmin = ref.watchIsAdmin();
  final members = ref.watch(accordMembersControllerProvider(serverKey, spaceId));
  final preview = ref.watch(rolePreviewControllerProvider);
  final previewRoleId = preview?.spaceId == spaceId ? preview?.roleId : null;
  final channel = channelId == null
      ? null
      : ref.watch(
          accordChannelsControllerProvider(serverKey, spaceId).select(
            (channels) => channels?.firstWhereOrNull((c) => c.id == channelId),
          ),
        );
  return VoiceModerationContext(
    space: space,
    members: members,
    channel: channel,
    currentUserId: currentUserId,
    currentUserIsAdmin: currentUserIsAdmin,
    previewRoleId: previewRoleId,
  );
}

/// The current user's voice moderation rights in [spaceId] (optionally scoped
/// to [channelId] overwrites and [targetUserId] role hierarchy), or
/// [VoiceModerationRights.none] outside a space.
VoiceModerationRights watchVoiceModerationRights(
  WidgetRef ref,
  String? spaceId, {
  String? channelId,
  String? targetUserId,
}) => watchVoiceModerationContext(
  ref,
  spaceId,
  channelId: channelId,
).rightsFor(targetUserId);

/// The voice channels of a space a member could be moved to from
/// [currentChannelId], in the order given.
List<AccordChannel> voiceMoveTargets(
  Iterable<AccordChannel> channels,
  String currentChannelId,
) => [
  for (final channel in channels)
    if (isVoiceChannelType(channel.type) && channel.id != currentChannelId)
      channel,
];

/// A participant a moderator is dragging to another voice channel.
@immutable
class VoiceMoveDrag {
  const VoiceMoveDrag({
    required this.serverKey,
    required this.spaceId,
    required this.fromChannelId,
    required this.userId,
    required this.name,
  });

  final String serverKey;
  final String spaceId;
  final String fromChannelId;
  final String userId;
  final String name;

  /// Whether dropping on the voice channel [channelId] of [spaceId] moves
  /// anyone.
  bool canDropOn(String spaceId, String channelId) =>
      spaceId == this.spaceId && channelId != fromChannelId;
}

AccordClient? _clientFor(WidgetRef ref, String serverKey) {
  final keyed = ref.read(accordAuthProvider.notifier).clientForKey(serverKey);
  if (keyed != null) return keyed;
  return serverKey.isEmpty ? ref.accordClient : null;
}

/// Moves the dragged participant into [channelId], reporting a refusal.
Future<void> moveVoiceParticipant(
  BuildContext context,
  WidgetRef ref,
  VoiceMoveDrag drag,
  String channelId,
) async {
  final client = _clientFor(ref, drag.serverKey);
  if (client == null) return;
  final result = await client.members.update(drag.spaceId, drag.userId, {
    'channel_id': channelId,
  });
  if (!result.ok && context.mounted) {
    showInfoSnack(
      context,
      result.errorMessageOr('Couldn’t move ${drag.name}.'),
    );
  }
}

/// Opens the voice moderation menu for [userId] in [channelId] of [spaceId].
///
/// On desktop layouts when [globalPosition] is provided (right-click), opens
/// an anchored popup menu next to the pointer. On touch/mobile layouts or when
/// [globalPosition] is null (long-press), opens a touch-friendly bottom action
/// sheet.
Future<void> showVoiceModerationMenu(
  BuildContext context, {
  required String serverKey,
  required String spaceId,
  required String channelId,
  required String userId,
  required String name,
  Offset? globalPosition,
  bool includeVolume = false,
  String? volumeServerKey,
  bool stream = false,
}) {
  final colors = BonfireThemeExtension.of(context);
  final effectiveVolumeServerKey = volumeServerKey ?? serverKey;
  if (shouldUseDesktopLayout(context) && globalPosition != null) {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return Future.value();
    final panel = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (includeVolume) ...[
          UserVolumePanel(
            serverKey: effectiveVolumeServerKey,
            userId: userId,
            name: name,
            stream: stream,
          ),
          const Divider(height: 1),
        ] else
          ListTile(
            dense: true,
            title: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        VoiceModerationPanel(
          serverKey: serverKey,
          spaceId: spaceId,
          channelId: channelId,
          userId: userId,
          useSheetMovePicker: false,
        ),
      ],
    );
    return showMenu<int>(
      context: context,
      color: colors.foreground,
      position: RelativeRect.fromRect(
        globalPosition & const Size(40, 40),
        Offset.zero & overlay.size,
      ),
      popUpAnimationStyle: AnimationStyle(
        duration: _kAnchoredMenuDuration,
      ),
      items: [_PanelMenuEntry(height: includeVolume ? 448 : 248, child: panel)],
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (includeVolume) ...[
              UserVolumePanel(
                serverKey: effectiveVolumeServerKey,
                userId: userId,
                name: name,
                stream: stream,
              ),
              const Divider(height: 1),
            ] else
              ListTile(
                leading: Icon(Icons.person_outline, color: colors.dirtyWhite),
                title: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(sheetCtx).textTheme.titleSmall,
                ),
              ),
            VoiceModerationPanel(
              serverKey: serverKey,
              spaceId: spaceId,
              channelId: channelId,
              userId: userId,
              useSheetMovePicker: true,
            ),
          ],
        ),
      ),
    ),
  );
}

/// Hosts an interactive panel inside [showMenu], providing a tight width so
/// [ListTile] and [CheckboxListTile] lay out cleanly inside [IntrinsicWidth].
class _PanelMenuEntry extends PopupMenuEntry<int> {
  const _PanelMenuEntry({required this.height, required this.child});

  final Widget child;

  @override
  final double height;

  @override
  bool represents(int? value) => false;

  @override
  State<_PanelMenuEntry> createState() => _PanelMenuEntryState();
}

class _PanelMenuEntryState extends State<_PanelMenuEntry> {
  @override
  Widget build(BuildContext context) =>
      SizedBox(width: 260, child: widget.child);
}

/// Server mute, server deafen, move and disconnect for the participant
/// [userId] in the voice channel [channelId] of [spaceId]. Shows only the
/// actions the current user may take (enforcing both permissions and role
/// hierarchy), and nothing without any.
class VoiceModerationPanel extends ConsumerStatefulWidget {
  const VoiceModerationPanel({
    super.key,
    required this.serverKey,
    required this.spaceId,
    required this.channelId,
    required this.userId,
    this.useSheetMovePicker,
  });

  final String serverKey;
  final String spaceId;
  final String channelId;
  final String userId;

  /// When true, tapping "Move To" opens a touch-friendly modal bottom sheet of
  /// target voice channels instead of a nested popup menu. Defaults to
  /// `!shouldUseDesktopLayout(context)`.
  final bool? useSheetMovePicker;

  @override
  ConsumerState<VoiceModerationPanel> createState() =>
      _VoiceModerationPanelState();
}

class _VoiceModerationPanelState extends ConsumerState<VoiceModerationPanel> {
  bool _busy = false;

  /// Sends a member update; closes the menu afterwards when [close].
  Future<void> _update(Map<String, dynamic> body, {bool close = false}) async {
    final client = _clientFor(ref, widget.serverKey);
    if (client == null) return;
    setState(() => _busy = true);
    final result = await client.members.update(
      widget.spaceId,
      widget.userId,
      body,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.ok) {
      showInfoSnack(context, result.errorMessageOr('That didn’t work.'));
      return;
    }
    if (close) Navigator.of(context).maybePop();
  }

  Future<void> _pickMoveTargetSheet(
    List<AccordChannel> targets,
    Map<String, Map<String, AccordVoiceState>> voiceCache,
  ) async {
    final colors = BonfireThemeExtension.of(context);
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                dense: true,
                title: Text(
                  'Move to channel',
                  style: Theme.of(sheetCtx).textTheme.titleSmall,
                ),
              ),
              const Divider(height: 1),
              for (final channel in targets)
                Builder(
                  builder: (_) {
                    final count = voiceUserCount(voiceCache, channel.id);
                    final occupancy = voiceOccupancyLabel(
                      count,
                      channel.userLimit,
                    );
                    final full = isVoiceChannelFull(count, channel.userLimit);
                    return ListTile(
                      leading: Icon(
                        channel.type == 'stage'
                            ? Icons.podcasts
                            : Icons.volume_up,
                        color: colors.gray,
                      ),
                      title: Text(
                        channel.name ?? channel.id,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: occupancy == null
                          ? null
                          : Text(
                              occupancy,
                              style: Theme.of(sheetCtx).textTheme.labelSmall!
                                  .copyWith(
                                    color: full ? colors.red : colors.gray,
                                  ),
                            ),
                      onTap: () => Navigator.of(sheetCtx).pop(channel.id),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await _update({'channel_id': chosen}, close: true);
  }

  @override
  Widget build(BuildContext context) {
    final rights = watchVoiceModerationRights(
      ref,
      widget.spaceId,
      channelId: widget.channelId,
      targetUserId: widget.userId,
    );
    if (!rights.any) return const SizedBox.shrink();

    final colors = BonfireThemeExtension.of(context);
    final useSheet =
        widget.useSheetMovePicker ?? !shouldUseDesktopLayout(context);
    final voiceCache = ref.watch(
      voiceStatesControllerProvider(widget.serverKey),
    );
    final voiceState = voiceCache[widget.channelId]?[widget.userId];
    final stage = watchIsStage(
      ref,
      widget.spaceId,
      widget.channelId,
      serverKey: widget.serverKey,
    );
    final serverMuted = voiceState?.mute ?? false;
    final serverDeafened = voiceState?.deaf ?? false;

    final targets = rights.move
        ? voiceMoveTargets(
            ref.watch(
                  accordChannelsControllerProvider(
                    widget.serverKey,
                    widget.spaceId,
                  ),
                ) ??
                const <AccordChannel>[],
            widget.channelId,
          )
        : const <AccordChannel>[];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        if (rights.mute)
          CheckboxListTile(
            key: const Key('voice-mod-mute'),
            dense: !useSheet,
            secondary: Icon(
              serverMuted ? Icons.mic_off : Icons.mic,
              size: 18,
              color: serverMuted ? colors.red : colors.dirtyWhite,
            ),
            title: const Text('Server Mute'),
            value: serverMuted,
            onChanged: _busy
                ? null
                : (value) => _update({'mute': value ?? false}),
          ),
        if (rights.mute && stage && voiceState != null)
          ListTile(
            key: const Key('voice-mod-stage'),
            dense: !useSheet,
            enabled: !_busy,
            leading: Icon(
              voiceState.suppress ? Icons.mic_external_on : Icons.group,
              size: 18,
              color: colors.dirtyWhite,
            ),
            title: Text(
              voiceState.suppress ? 'Invite to Speak' : 'Move to Audience',
            ),
            onTap: () async {
              setState(() => _busy = true);
              await updateStage(
                context,
                ref,
                serverKey: widget.serverKey,
                spaceId: widget.spaceId,
                userId: widget.userId,
                suppress: !voiceState.suppress,
              );
              if (mounted) setState(() => _busy = false);
            },
          ),
        if (rights.deafen)
          CheckboxListTile(
            key: const Key('voice-mod-deafen'),
            dense: !useSheet,
            secondary: Icon(
              serverDeafened ? Icons.headset_off : Icons.headset,
              size: 18,
              color: serverDeafened ? colors.red : colors.dirtyWhite,
            ),
            title: const Text('Server Deafen'),
            value: serverDeafened,
            onChanged: _busy
                ? null
                : (value) => _update({'deaf': value ?? false}),
          ),
        if (rights.move && targets.isNotEmpty)
          if (useSheet)
            ListTile(
              key: const Key('voice-mod-move'),
              enabled: !_busy,
              leading: Icon(
                Icons.drive_file_move_outlined,
                size: 20,
                color: colors.dirtyWhite,
              ),
              title: const Text('Move To'),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => _pickMoveTargetSheet(targets, voiceCache),
            )
          else
            PopupMenuButton<String>(
              key: const Key('voice-mod-move'),
              enabled: !_busy,
              tooltip: 'Move to another voice channel',
              onSelected: (channelId) =>
                  _update({'channel_id': channelId}, close: true),
              itemBuilder: (menuCtx) => [
                for (final channel in targets)
                  PopupMenuItem(
                    value: channel.id,
                    child: Row(
                      children: [
                        Icon(
                          channel.type == 'stage'
                              ? Icons.podcasts
                              : Icons.volume_up,
                          size: 16,
                          color: colors.gray,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            channel.name ?? channel.id,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (voiceOccupancyLabel(
                              voiceUserCount(voiceCache, channel.id),
                              channel.userLimit,
                            )
                            case final label?) ...[
                          const SizedBox(width: 8),
                          Text(
                            label,
                            style: Theme.of(menuCtx).textTheme.labelSmall!
                                .copyWith(
                                  color:
                                      isVoiceChannelFull(
                                        voiceUserCount(voiceCache, channel.id),
                                        channel.userLimit,
                                      )
                                      ? colors.red
                                      : colors.gray,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
              child: ListTile(
                dense: true,
                leading: Icon(
                  Icons.drive_file_move_outlined,
                  size: 18,
                  color: colors.dirtyWhite,
                ),
                title: const Text('Move To'),
                trailing: const Icon(Icons.chevron_right, size: 18),
              ),
            ),
        if (rights.move)
          ListTile(
            key: const Key('voice-mod-disconnect'),
            dense: !useSheet,
            enabled: !_busy,
            leading: Icon(Icons.call_end, size: 18, color: colors.red),
            title: Text('Disconnect', style: TextStyle(color: colors.red)),
            onTap: () => _update({'channel_id': null}, close: true),
          ),
      ],
    );
  }
}
