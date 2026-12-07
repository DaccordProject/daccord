part of 'accord_home.dart';

/// Payload carried while dragging a rail item, so a drop target can tell a
/// space drag (reorder / move between folders) from a folder drag (reorder the
/// whole folder) without overloading a bare id string.
sealed class _RailDrag {
  const _RailDrag();
}

class _SpaceDrag extends _RailDrag {
  const _SpaceDrag(this.spaceId);
  final String spaceId;
}

class _FolderDrag extends _RailDrag {
  const _FolderDrag(this.folderId);
  final String folderId;
}

/// A drop zone occupying the track between two rail items, so a space or folder
/// can be inserted *at* that position (e.g. between a space and a folder)
/// instead of only onto an icon. Grows and shows an insertion bar while a
/// compatible drag hovers it.
class _InsertionGap extends StatelessWidget {
  const _InsertionGap({required this.onDropSpace, required this.onDropFolder});

  /// A space [spaceId] was dropped in this gap: place it here as a standalone
  /// rail entry (pulled out of any folder it was in).
  final ValueChanged<String> onDropSpace;

  /// A folder [folderId] was dropped in this gap: move the whole folder here.
  final ValueChanged<String> onDropFolder;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return DragTarget<_RailDrag>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (d) {
        switch (d.data) {
          case _SpaceDrag(:final spaceId):
            onDropSpace(spaceId);
          case _FolderDrag(:final folderId):
            onDropFolder(folderId);
        }
      },
      builder: (context, candidate, _) {
        final active = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: active ? 24 : 12,
          alignment: Alignment.center,
          child: active
              ? Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                )
              : null,
        );
      },
    );
  }
}

/// A space icon that can be dragged to reorder (drop in the gaps between tiles)
/// or to group: dropping another space *onto* it merges the two into a new
/// folder (Discord-style), and dropping a folder onto it reorders that folder
/// before this space.
class _DraggableSpace extends StatelessWidget {
  const _DraggableSpace({
    required this.space,
    required this.cdnUrl,
    required this.selected,
    required this.onTap,
    required this.onMergeSpace,
    required this.onDropFolderBefore,
    required this.onMenu,
    required this.entityKey,
    this.serverKey = '',
  });

  final AccordSpace space;
  final String? cdnUrl;
  final bool selected;
  final VoidCallback onTap;

  /// A space [spaceId] was dropped *onto* this tile: group the two into a new
  /// folder (drop between tiles to reorder instead).
  final ValueChanged<String> onMergeSpace;

  /// A folder [folderId] was dropped on this tile: move the whole folder before
  /// this space.
  final ValueChanged<String> onDropFolderBefore;

  /// Open the space's management menu: anchored at [position] (desktop
  /// right-click) or as a sheet when it is null (touch long-press).
  final void Function(Offset? position) onMenu;
  final String serverKey;
  final String entityKey;

  @override
  Widget build(BuildContext context) {
    final icon = _SpaceIcon(
      space: space,
      selected: selected,
      cdnUrl: cdnUrl,
      serverKey: serverKey,
      onTap: onTap,
    );
    return DragTarget<_RailDrag>(
      onWillAcceptWithDetails: (d) => switch (d.data) {
        _SpaceDrag(:final spaceId) => spaceId != entityKey,
        _FolderDrag() => true,
      },
      onAcceptWithDetails: (d) {
        switch (d.data) {
          case _SpaceDrag(:final spaceId):
            onMergeSpace(spaceId);
          case _FolderDrag(:final folderId):
            onDropFolderBefore(folderId);
        }
      },
      builder: (context, candidate, _) => Opacity(
        opacity: candidate.isNotEmpty ? 0.5 : 1,
        child: RailDraggable<_RailDrag>(
          data: _SpaceDrag(entityKey),
          tooltip: space.name,
          feedback: Material(
            color: Colors.transparent,
            child: _SpaceIcon(
              space: space,
              selected: false,
              cdnUrl: cdnUrl,
              serverKey: serverKey,
              onTap: () {},
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: icon),
          // Drag drives reorder / grouping; the management menu (new folder,
          // move/remove, leave) opens via long-press on touch and right-click on
          // desktop so it stays reachable everywhere.
          onMenu: onMenu,
          child: icon,
        ),
      ),
    );
  }
}

class _SpaceIcon extends ConsumerWidget {
  const _SpaceIcon({
    required this.space,
    required this.selected,
    required this.cdnUrl,
    required this.onTap,
    this.serverKey = '',
  });

  final AccordSpace space;
  final bool selected;
  final String? cdnUrl;

  /// Null where the icon is shown for identification only (the hidden-servers
  /// sheet, whose row action is its own "Unhide" button) — a no-op `onTap`
  /// would present the icon as interactive when it isn't (#306).
  final VoidCallback? onTap;

  /// The connection that owns this space, so the unread badge reads that
  /// server's read state (snowflakes collide across servers).
  final String serverKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    // Roll up this server's READY-hydrated + live read state into one rail
    // indicator, filtered by the user's mute settings so the rail agrees with
    // the notification gate. Filtering here rather than in `markUnread` means
    // unmuting reveals what arrived while muted immediately. Only the slices
    // that matter are watched, so an unrelated settings write (a draft
    // keystroke) or another space's read state can't rebuild every rail icon;
    // `channelNotificationsFor` builds a fresh map, so the stored map is
    // watched instead.
    final spaceMuted = ref.watch(
      settingsControllerProvider.select(
        (s) => s.isSpaceMuted(serverKey, space.id),
      ),
    );
    ref.watch(settingsControllerProvider.select((s) => s.channelNotifications));
    final channelLevels = ref
        .read(settingsControllerProvider)
        .channelNotificationsFor(serverKey);
    final (:unread, :mentions) = ref.watch(
      readStateControllerProvider(serverKey).select(
        (readState) => (
          unread: readState.spaceShowsUnread(
            space.id,
            spaceMuted: spaceMuted,
            channelLevels: channelLevels,
          ),
          mentions: readState.visibleMentionsInSpace(
            space.id,
            spaceMuted: spaceMuted,
            channelLevels: channelLevels,
          ),
        ),
      ),
    );
    final hasUnread = !selected && unread;
    // Dim the icon while its server's gateway is down, so an unreachable space
    // reads as offline rather than just unselected.
    final unreachable =
        serverKey.isNotEmpty &&
        (ref
                .watch(
                  connectionsControllerProvider.select(
                    (s) => s.connectionFor(serverKey)?.status,
                  ),
                )
                ?.isUnreachable ??
            false);
    // No Tooltip here: in the rail, [RailDraggable] owns the name tooltip (its
    // long-press trigger must not compete with the drag / menu gesture), and
    // the other host — the hidden-servers sheet — prints the name beside it.
    return Center(
      child: _Hover(
        builder: (hovered) {
          // Round at rest, rounded-square when hovered or selected; a white
          // pill at the rail edge indicates unread (short), hovered (medium),
          // or selected (tall).
          final radius = BorderRadius.circular(selected || hovered ? 16 : 24);
          final pillHeight = selected
              ? 40.0
              : hovered
              ? 20.0
              : hasUnread
              ? 8.0
              : 0.0;
          return GestureDetector(
            onTap: onTap,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -16,
                  top: (48 - pillHeight) / 2,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 8,
                    height: pillHeight,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.horizontal(
                        right: Radius.circular(4),
                      ),
                    ),
                  ),
                ),
                Opacity(
                  opacity: unreachable ? 0.4 : 1.0,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 48,
                    height: 48,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: selected || hovered
                          ? colors.primary
                          : colors.background,
                      borderRadius: radius,
                    ),
                    alignment: Alignment.center,
                    child: _SpaceIconImage(space: space, cdnUrl: cdnUrl),
                  ),
                ),
                if (mentions > 0)
                  Positioned(
                    right: -4,
                    bottom: -2,
                    child: _MentionBadge(count: mentions),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Rebuilds [builder] when the pointer enters or leaves this region.
class _Hover extends StatefulWidget {
  const _Hover({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_Hover> createState() => _HoverState();
}

class _HoverState extends State<_Hover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: widget.builder(_hovered),
  );
}

/// Image and initials shared by ordinary rail tiles and folder miniatures.
/// Interaction, clipping, selection, and unread badges belong to the host tile.
class _SpaceIconImage extends StatelessWidget {
  const _SpaceIconImage({
    required this.space,
    required this.cdnUrl,
    this.size = 48,
  });

  final AccordSpace space;
  final String? cdnUrl;
  final double size;

  String get _initials {
    final name = space.name.trim();
    if (name.isEmpty) return '?';
    final parts = name.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts[1].substring(0, 1))
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final iconUrl = accordSpaceIconUrl(space, cdnUrl);
    final fallback = Center(
      child: Text(
        _initials,
        style: Theme.of(context).textTheme.titleSmall!.copyWith(
          color: Colors.white,
          fontSize: size < 48 ? size / 2 : null,
        ),
      ),
    );
    return SizedBox.square(
      dimension: size,
      child: iconUrl == null
          ? fallback
          : CachedNetworkImage(
              imageUrl: iconUrl,
              width: size,
              height: size,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              placeholder: (_, _) => fallback,
              errorWidget: (_, _, _) => fallback,
            ),
    );
  }
}

/// A 48×48 circular utility tile for the rail (Discord-style "home"-row
/// button): a dark round background with a single icon and a tooltip. Backs
/// the DM, add-server and hidden-servers affordances below, which differ only
/// in tooltip, icon, icon size and icon color.
class _RailIconTile extends StatelessWidget {
  const _RailIconTile({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.iconSize,
    this.iconColor,
    this.hasUnread = false,
    this.mentionCount = 0,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final double? iconSize;

  /// Icon tint; defaults to the theme's `dirtyWhite`.
  final Color? iconColor;
  final bool hasUnread;
  final int mentionCount;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Center(
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTap: onTap,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(24),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: iconSize,
                  color: iconColor ?? colors.dirtyWhite,
                ),
              ),
              if (mentionCount > 0)
                Positioned(
                  right: -4,
                  top: -2,
                  child: _MentionBadge(count: mentionCount),
                )
              else if (hasUnread)
                Positioned(
                  left: -4,
                  top: 18,
                  child: Container(
                    width: 8,
                    height: 12,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.horizontal(
                        right: Radius.circular(4),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Direct Messages affordance pinned at the top of the rail, styled as a
/// space-icon tile (Discord-style "home" button) rather than a small footer
/// icon. Opens the DM/friends modal.
class _DirectMessagesButton extends ConsumerWidget {
  const _DirectMessagesButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connections = ref.watch(
      connectionsControllerProvider.select((state) => state.connections),
    );
    // The stored map, not a per-server copy, so other settings writes don't
    // rebuild this tile.
    ref.watch(settingsControllerProvider.select((s) => s.channelNotifications));
    final settings = ref.read(settingsControllerProvider);
    var hasUnread = false;
    var mentions = 0;
    for (final connection in connections) {
      final levels = settings.channelNotificationsFor(connection.key);
      final summary = ref.watch(
        readStateControllerProvider(connection.key).select((snapshot) {
          var unread = false;
          var count = 0;
          for (final entry in snapshot.entries.values) {
            if (entry.spaceId != null ||
                !UnreadIndicatorGate.countsTowardSpace(
                  spaceMuted: false,
                  channelLevel: levels[entry.channelId],
                )) {
              continue;
            }
            unread = true;
            count += entry.mentions;
          }
          return (hasUnread: unread, mentions: count);
        }),
      );
      hasUnread = hasUnread || summary.hasUnread;
      mentions += summary.mentions;
    }
    return _RailIconTile(
      tooltip: 'Direct messages',
      icon: Icons.chat_bubble_outline,
      iconSize: 22,
      hasUnread: hasUnread,
      mentionCount: mentions,
      onTap: onTap,
    );
  }
}

/// The "Add a Server" (+) affordance at the foot of the rail's space list.
class _AddServerButton extends StatelessWidget {
  const _AddServerButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _RailIconTile(
    tooltip: 'Add a server',
    icon: Icons.add,
    iconColor: const Color(0xFF43B581),
    onTap: onTap,
  );
}

/// A small affordance at the foot of the rail showing how many servers are
/// hidden; tapping it opens the restore sheet.
class _HiddenServersButton extends StatelessWidget {
  const _HiddenServersButton({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _RailIconTile(
    tooltip: '$count hidden ${count == 1 ? 'server' : 'servers'}',
    icon: Icons.visibility_off_outlined,
    iconSize: 20,
    onTap: onTap,
  );
}
