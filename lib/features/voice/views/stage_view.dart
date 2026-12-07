import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/member/views/accord_member_avatar.dart';
import 'package:bonfire/features/spaces/controllers/role_preview.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/utils/participant_display.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/views/voice_moderation_menu.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Watches the [AccordChannel] for [channelId] in [spaceId], or null.
AccordChannel? _watchStageChannel(
  WidgetRef ref,
  String? spaceId,
  String channelId, {
  String? serverKey,
}) {
  if (spaceId == null) return null;
  final key = serverKey ?? ref.watchActiveServerKey() ?? '';
  return ref.watch(
    accordChannelsControllerProvider(key, spaceId).select(
      (channels) => channels?.firstWhereOrNull((c) => c.id == channelId),
    ),
  );
}

/// Whether [channelId] of [spaceId] (on [serverKey], or the active server) is
/// a stage channel.
bool watchIsStage(
  WidgetRef ref,
  String? spaceId,
  String channelId, {
  String? serverKey,
}) => _watchStageChannel(
  ref,
  spaceId,
  channelId,
  serverKey: serverKey,
)?.type == 'stage';

/// Whether the current user has effective `speak` permission on [channelId] in
/// [spaceId] (honoring channel overwrites, role preview, and admin/owner
/// bypass). Falls back to `true` if space role metadata is not yet loaded.
bool watchCanRequestToSpeak(
  WidgetRef ref,
  String? spaceId,
  String channelId, {
  String? serverKey,
}) {
  if (spaceId == null) return false;
  final space = ref.watch(
    spacesControllerProvider.select(
      (spaces) => spaces?.firstWhereOrNull((s) => s.id == spaceId),
    ),
  );
  if (space == null || space.roles.isEmpty) return true;

  final key = serverKey ?? ref.watchActiveServerKey() ?? '';
  final currentUserId = ref.watchUserId() ?? '';
  final currentUserIsAdmin = ref.watchIsAdmin();
  final members = ref.watch(accordMembersControllerProvider(key, spaceId));
  final preview = ref.watch(rolePreviewControllerProvider);
  final previewRoleId = preview?.spaceId == spaceId ? preview?.roleId : null;
  final channel = _watchStageChannel(ref, spaceId, channelId, serverKey: key);

  final selfMember = currentUserId.isEmpty ? null : members?[currentUserId];
  var perms = accordEffectivePermissions(
    space: space,
    selfMember: selfMember,
    roles: space.roles,
    currentUserId: currentUserId,
    currentUserIsAdmin: currentUserIsAdmin,
    previewRoleId: previewRoleId,
  );
  if (channel != null && channel.permissionOverwrites.isNotEmpty) {
    final everyoneRoleId =
        space.roles.firstWhereOrNull((r) => r.position == 0)?.id ?? '';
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
  return accordHasPermission(perms, AccordPermission.speak);
}

AccordClient? _stageClientFor(WidgetRef ref, String serverKey) {
  final keyed = ref.read(accordAuthProvider.notifier).clientForKey(serverKey);
  if (keyed != null) return keyed;
  return serverKey.isEmpty ? ref.accordClient : null;
}

/// Sends a stage update for [userId] (`@me` for yourself), reporting a refusal.
Future<bool> updateStage(
  BuildContext context,
  WidgetRef ref, {
  required String serverKey,
  required String spaceId,
  required String userId,
  bool? suppress,
  bool? requestToSpeak,
}) async {
  final client = _stageClientFor(ref, serverKey);
  if (client == null) return false;
  final result = await client.voice.updateStage(
    spaceId,
    userId,
    suppress: suppress,
    requestToSpeak: requestToSpeak,
  );
  if (!result.ok && context.mounted) {
    showInfoSnack(context, result.errorMessageOr('That didn’t work.'));
  }
  return result.ok;
}

/// Connected stage channel layout: optional stage topic banner, speakers grid
/// (or empty-stage prompt), and the [StageAudiencePanel] below.
class StageView extends ConsumerWidget {
  const StageView({
    super.key,
    required this.channelId,
    required this.spaceId,
    required this.speakers,
    required this.speakersGrid,
  });

  final String channelId;
  final String spaceId;
  final List<AccordVoiceState> speakers;
  final Widget speakersGrid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final desktop = shouldUseDesktopLayout(context);
    final channel = _watchStageChannel(ref, spaceId, channelId);
    final topic = channel?.topic?.trim();
    final moderator = watchVoiceModerationRights(
      ref,
      spaceId,
      channelId: channelId,
    ).mute;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (topic != null && topic.isNotEmpty)
          Container(
            key: const Key('stage-topic'),
            padding: EdgeInsets.symmetric(
              horizontal: desktop ? 16 : 12,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: colors.foreground,
              border: Border(
                bottom: BorderSide(color: colors.background, width: 1),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.podcasts, size: 15, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    topic,
                    maxLines: desktop ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.dirtyWhite,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            desktop ? 16 : 12,
            10,
            desktop ? 16 : 12,
            2,
          ),
          child: Text(
            'SPEAKERS — ${speakers.length}',
            key: const Key('stage-speakers-header'),
            style: theme.textTheme.labelSmall!.copyWith(
              color: colors.gray,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: speakers.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.podcasts,
                          size: desktop ? 36 : 30,
                          color: colors.gray,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'No one is on stage yet.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.dirtyWhite,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          moderator
                              ? 'Step up to speak or invite someone from the audience.'
                              : 'Raise your hand below to ask a moderator to speak.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.gray,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : speakersGrid,
        ),
        StageAudiencePanel(channelId: channelId, spaceId: spaceId),
      ],
    );
  }
}

/// The stage's audience under the speakers: raised hands first, each with an
/// "Invite" button for stage moderators (enforcing channel permissions and role
/// hierarchy). Adapts its layout between desktop chips and touch-friendly
/// mobile queue rows via [shouldUseDesktopLayout].
class StageAudiencePanel extends ConsumerStatefulWidget {
  const StageAudiencePanel({
    super.key,
    required this.channelId,
    required this.spaceId,
  });

  final String channelId;
  final String spaceId;

  @override
  ConsumerState<StageAudiencePanel> createState() => _StageAudiencePanelState();
}

class _StageAudiencePanelState extends ConsumerState<StageAudiencePanel> {
  final Set<String> _inviting = {};

  Future<void> _invite(String serverKey, String userId) async {
    if (_inviting.contains(userId)) return;
    setState(() => _inviting.add(userId));
    try {
      await updateStage(
        context,
        ref,
        serverKey: serverKey,
        spaceId: widget.spaceId,
        userId: userId,
        suppress: false,
      );
    } finally {
      if (mounted) setState(() => _inviting.remove(userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final desktop = shouldUseDesktopLayout(context);
    final serverKey = ref.watchActiveServerKey() ?? '';
    final states =
        ref
            .watch(
              voiceStatesControllerProvider(
                serverKey,
              ).select((cache) => cache[widget.channelId]),
            )
            ?.values ??
        const <AccordVoiceState>[];
    final audience = stageAudience(states);
    final raised = [
      for (final vs in audience)
        if (hasRaisedHand(vs)) vs,
    ];
    final listeners = [
      for (final vs in audience)
        if (!hasRaisedHand(vs)) vs,
    ];
    final moderation = watchVoiceModerationContext(
      ref,
      widget.spaceId,
      channelId: widget.channelId,
    );
    final members = ref.watch(
      accordMembersControllerProvider(serverKey, widget.spaceId),
    );
    final users = ref.watch(accordUsersControllerProvider(serverKey));
    final cdnUrl = ref.watchCdnUrl();
    final ensure = ref
        .read(accordUsersControllerProvider(serverKey).notifier)
        .ensure;

    final maxHeight = desktop
        ? 200.0
        : (MediaQuery.sizeOf(context).height * 0.35).clamp(140.0, 240.0);

    ParticipantDisplay displayFor(String userId) => participantDisplay(
      userId,
      members: members,
      users: users,
      cdnUrl: cdnUrl,
      ensure: ensure,
    );

    void Function(Offset? position)? moderationOpener(
      String userId,
      String name,
      VoiceModerationRights rights,
    ) {
      if (!rights.any) return null;
      return (position) => showVoiceModerationMenu(
        context,
        serverKey: serverKey,
        spaceId: widget.spaceId,
        channelId: widget.channelId,
        userId: userId,
        name: name,
        globalPosition: position,
      );
    }

    return Container(
      key: const Key('stage-audience'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: EdgeInsets.fromLTRB(
        desktop ? 16 : 12,
        8,
        desktop ? 16 : 12,
        8,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.foreground)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'AUDIENCE — ${audience.length}',
                style: theme.textTheme.labelSmall!.copyWith(
                  color: colors.gray,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (raised.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  key: const Key('stage-raised-count'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.back_hand, size: 11, color: colors.primary),
                      const SizedBox(width: 4),
                      Text(
                        '${raised.length} raised',
                        style: theme.textTheme.labelSmall!.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Flexible(
            child: SingleChildScrollView(
              child: desktop
                  ? Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final vs in audience)
                          Builder(
                            builder: (_) {
                              final display = displayFor(vs.userId);
                              final rights = moderation.rightsFor(vs.userId);
                              final busy = _inviting.contains(vs.userId);
                              return _AudienceChip(
                                key: ValueKey('stage-audience-${vs.userId}'),
                                display: display,
                                raised: hasRaisedHand(vs),
                                busy: busy,
                                onInvite: rights.mute
                                    ? () => _invite(serverKey, vs.userId)
                                    : null,
                                onOpenModeration: moderationOpener(
                                  vs.userId,
                                  display.name,
                                  rights,
                                ),
                              );
                            },
                          ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final vs in raised)
                          Builder(
                            builder: (_) {
                              final display = displayFor(vs.userId);
                              final rights = moderation.rightsFor(vs.userId);
                              final busy = _inviting.contains(vs.userId);
                              return _MobileRaisedHandRow(
                                key: ValueKey('stage-audience-${vs.userId}'),
                                display: display,
                                busy: busy,
                                onInvite: rights.mute
                                    ? () => _invite(serverKey, vs.userId)
                                    : null,
                                onOpenModeration: moderationOpener(
                                  vs.userId,
                                  display.name,
                                  rights,
                                ),
                              );
                            },
                          ),
                        if (raised.isNotEmpty && listeners.isNotEmpty)
                          const SizedBox(height: 6),
                        if (listeners.isNotEmpty)
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final vs in listeners)
                                Builder(
                                  builder: (_) {
                                    final display = displayFor(vs.userId);
                                    final rights = moderation.rightsFor(
                                      vs.userId,
                                    );
                                    final busy = _inviting.contains(vs.userId);
                                    return _AudienceChip(
                                      key: ValueKey(
                                        'stage-audience-${vs.userId}',
                                      ),
                                      display: display,
                                      raised: false,
                                      busy: busy,
                                      compact: false,
                                      onInvite: rights.mute
                                          ? () => _invite(serverKey, vs.userId)
                                          : null,
                                      onOpenModeration: moderationOpener(
                                        vs.userId,
                                        display.name,
                                        rights,
                                      ),
                                    );
                                  },
                                ),
                            ],
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AudienceChip extends StatelessWidget {
  const _AudienceChip({
    super.key,
    required this.display,
    required this.raised,
    required this.busy,
    required this.onInvite,
    this.onOpenModeration,
    this.compact = true,
  });

  final ParticipantDisplay display;
  final bool raised;
  final bool busy;
  final VoidCallback? onInvite;
  final void Function(Offset? globalPosition)? onOpenModeration;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final chip = Container(
      padding: EdgeInsets.fromLTRB(
        compact ? 4 : 6,
        compact ? 4 : 6,
        compact ? 8 : 10,
        compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(16),
        border: raised ? Border.all(color: colors.primary) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AccordMemberAvatar(
            avatarUrl: display.avatarUrl,
            initial: accordInitial(display.name),
            radius: compact ? 12 : 14,
            backgroundColor: display.color,
            initialStyle: TextStyle(fontSize: compact ? 11 : 12),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              display.name,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (raised) ...[
            const SizedBox(width: 4),
            Icon(
              Icons.back_hand,
              size: 14,
              color: colors.primary,
              semanticLabel: 'Hand raised',
            ),
          ],
          if (onInvite != null) ...[
            const SizedBox(width: 4),
            InkWell(
              onTap: busy ? null : onInvite,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 4 : 8,
                  vertical: compact ? 2 : 4,
                ),
                child: Text(
                  'Invite',
                  style: TextStyle(
                    color: busy ? colors.gray : colors.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    if (onOpenModeration == null) return chip;
    return GestureDetector(
      onSecondaryTapUp: (d) => onOpenModeration!(d.globalPosition),
      onLongPress: () => onOpenModeration!(null),
      child: chip,
    );
  }
}

/// Touch-friendly row for raised hands on mobile layouts: keeps the "Invite"
/// action large and unambiguous for stage moderators on small screens.
class _MobileRaisedHandRow extends StatelessWidget {
  const _MobileRaisedHandRow({
    super.key,
    required this.display,
    required this.busy,
    required this.onInvite,
    this.onOpenModeration,
  });

  final ParticipantDisplay display;
  final bool busy;
  final VoidCallback? onInvite;
  final void Function(Offset? globalPosition)? onOpenModeration;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final row = Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.primary),
      ),
      child: Row(
        children: [
          AccordMemberAvatar(
            avatarUrl: display.avatarUrl,
            initial: accordInitial(display.name),
            radius: 15,
            backgroundColor: display.color,
            initialStyle: const TextStyle(fontSize: 12),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              display.name,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          Icon(
            Icons.back_hand,
            size: 16,
            color: colors.primary,
            semanticLabel: 'Hand raised',
          ),
          if (onInvite != null) ...[
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: busy ? null : onInvite,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(64, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('Invite'),
            ),
          ],
        ],
      ),
    );
    if (onOpenModeration == null) return row;
    return GestureDetector(
      onLongPress: () => onOpenModeration!(null),
      child: row,
    );
  }
}
