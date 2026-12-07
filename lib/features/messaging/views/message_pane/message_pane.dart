/// The message pane shown for the selected channel on the home screen: channel
/// header, scrolling message history (with paging, grouping, bulk selection),
/// typing indicator, and composer — plus the voice/forum channel views it
/// delegates to. [MessagePane] is the sole public entry point; everything else
/// in the `part` files stays private to this library.
library;

import 'package:bonfire/features/automod/views/block_attachment_dialog.dart';

import 'dart:async';
import 'package:bonfire/features/messaging/views/private_chat_security.dart';
import 'package:bonfire/features/messaging/views/private_chat_devices.dart';
import 'package:bonfire/features/messaging/views/encrypted_attachment.dart';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/controllers/muted_channels.dart';
import 'package:bonfire/features/channels/controllers/read_state.dart';
import 'package:bonfire/features/channels/utils/mark_channel_read.dart';
import 'package:bonfire/features/channels/utils/toggle_channel_mute.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:bonfire/features/member/views/accord_member_avatar.dart';
import 'package:bonfire/features/member/views/accord_member_popout.dart';
import 'package:bonfire/features/messaging/controllers/accord_emojis.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/controllers/app_commands.dart';
import 'package:bonfire/features/messaging/controllers/message_jump.dart';
import 'package:bonfire/features/messaging/controllers/pending_uploads.dart';
import 'package:bonfire/features/messaging/models/pending_upload.dart';
import 'package:bonfire/features/messaging/utils/message_visibility.dart';
import 'package:bonfire/features/messaging/utils/send_cooldown.dart';
import 'package:bonfire/features/messaging/controllers/typing.dart';
import 'package:bonfire/features/messaging/utils/attachment_limits.dart';
import 'package:bonfire/features/messaging/utils/attachment_types.dart';
import 'package:bonfire/features/messaging/utils/attachment_withdrawal.dart';
import 'package:bonfire/features/messaging/utils/composer_input.dart';
import 'package:bonfire/features/messaging/utils/dropped_entity.dart';
import 'package:bonfire/features/messaging/utils/emoji_catalog.dart';
import 'package:bonfire/features/messaging/utils/forward_message.dart';
import 'package:bonfire/features/messaging/views/box/accord_embed_box.dart';
import 'package:bonfire/features/messaging/views/box/accord_markdown_box.dart'
    show MessageTextMenuScope;
import 'package:bonfire/features/messaging/utils/message_display.dart';
import 'package:bonfire/features/messaging/views/message_body.dart';
import 'package:bonfire/features/messaging/views/emoji_picker.dart';
import 'package:bonfire/features/messaging/views/forum_view.dart';
import 'package:bonfire/features/messaging/views/forward_message_dialog.dart';
import 'package:bonfire/features/experiences/views/arcade.dart';
import 'package:bonfire/features/messaging/utils/emoticons.dart';
import 'package:bonfire/features/messaging/utils/interaction_logic.dart';
import 'package:bonfire/features/messaging/views/command_picker.dart';
import 'package:bonfire/features/messaging/views/message_components.dart';
import 'package:bonfire/features/messaging/views/image_lightbox.dart';
import 'package:bonfire/features/messaging/views/inline_audio_player.dart';
import 'package:bonfire/features/messaging/views/inline_video_player.dart';
import 'package:bonfire/features/messaging/views/message_media_gate.dart';
import 'package:bonfire/features/messaging/views/message_author_header.dart';
import 'package:bonfire/features/messaging/views/pinned_messages.dart';
import 'package:bonfire/features/messaging/views/poll_view.dart';
import 'package:bonfire/features/messaging/views/stickers.dart';
import 'package:bonfire/features/messaging/views/thread_view.dart';
import 'package:bonfire/features/messaging/views/voice_message_recorder.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/notifications/utils/notification_gate.dart';
import 'package:bonfire/features/onboarding/models/onboarding_step.dart';
import 'package:bonfire/features/onboarding/views/onboarding_anchors.dart';
import 'package:bonfire/features/server/controllers/server_limits.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/message_time.dart';
import 'package:bonfire/features/spaces/views/accord_reports.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/shared/components/async_state_views.dart';
import 'package:bonfire/shared/components/context_menu.dart';
import 'package:bonfire/shared/components/server_unreachable.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/confirm_dialog.dart';
import 'package:bonfire/shared/utils/in_app_links.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/shared/utils/restore_failed_send.dart';
import 'package:bonfire/shared/utils/server_timestamp.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:collection/collection.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';

export 'package:bonfire/features/messaging/views/emoji_picker.dart'
    show superReactionColor;

part 'attachments.dart';
part 'composer.dart';
part 'composer_emoji.dart';
part 'dividers.dart';
part 'mention_popup.dart';
part 'message_row.dart';
part 'message_row_actions.dart';
part 'mute_button.dart';
part 'reactions.dart';

class MessagePane extends ConsumerStatefulWidget {
  const MessagePane({
    super.key,
    required this.channel,
    required this.channelId,
    required this.spaceId,
    this.panel = false,
    this.panelTitle,
    this.onClosePanel,
    this.headerLeading,
    this.headerTitle,
    this.headerActions = const [],
    this.onCompactHeaderMenu,
    this.composerHint,
    this.canManageMessagesOverride,
    this.onUserTap,
    this.onUserContextMenu,
  });

  final AccordChannel? channel;
  final String? channelId;
  final String? spaceId;

  /// Renders the channel's *text chat only*, in the slimmer presentation used
  /// by the voice channel view's side panel (see [VoiceTextPanel]): a compact
  /// header with a left divider instead of the full 48px channel header, and no
  /// delegation to [VoiceChannelView] — a voice channel shows its chat here
  /// rather than recursing back into the voice view that embedded this pane.
  ///
  /// Everything below the header is the same widget tree the regular pane
  /// builds, so a voice channel's chat keeps every text-channel affordance:
  /// context menus, reactions, replies, threads, edit/delete/pin/report,
  /// attachments and history paging (#210).
  final bool panel;

  /// Header title for [panel] mode, when the caller knows the channel name but
  /// not the [AccordChannel] itself. Falls back to the channel's own name.
  final String? panelTitle;

  /// Closes the panel. When null (or outside [panel] mode) no close button is
  /// shown.
  final VoidCallback? onClosePanel;

  /// Optional DM-style header pieces. Normal channels use the built-in channel
  /// icon and name; callers such as the direct-message dialog can supply a back
  /// button/avatar, recipient title, and call/group actions while retaining the
  /// shared pin and notification controls.
  final Widget? headerLeading;
  final Widget? headerTitle;
  final List<Widget> headerActions;

  /// Opts into a compact header for narrow panes (phones): [headerActions] and
  /// the pane's own pin/notification/encryption icons give way to one overflow
  /// button, which calls this with the pane's entries so the caller can show
  /// them alongside its own in a single labelled menu. A row of unlabelled
  /// icons otherwise squeezes the title out and overflows the header.
  final void Function(List<AccordMenuEntry> paneEntries)? onCompactHeaderMenu;

  /// Composer placeholder for channels without a name (DMs); defaults to
  /// "Message #channel".
  final String? composerHint;

  /// Explicit message-management capability for contexts without a space role
  /// model. Accord grants DM participants channel permissions directly, so DM
  /// panes pass true while space channels continue using resolved permissions.
  final bool? canManageMessagesOverride;

  /// User interactions for contexts that do not have a space member popout.
  /// In a DM these open the account-level profile/context menu supplied by the
  /// DM feature; normal channels keep using [showAccordMemberPopout].
  final ValueChanged<AccordUser>? onUserTap;
  final void Function(AccordUser user, Offset? globalPosition)?
  onUserContextMenu;

  @override
  ConsumerState<MessagePane> createState() => _MessagePaneState();
}

/// Header width below which [MessagePane.onCompactHeaderMenu] collapses the
/// header actions into one overflow menu: roughly a phone in portrait.
const _compactHeaderWidth = 520.0;

/// The compact header's single overflow button. Watches the channel's
/// notification state so the entry it hands to [onOpen] describes the current
/// level, then opens the labelled notification choices when picked.
class _CompactHeaderMenuButton extends ConsumerWidget {
  const _CompactHeaderMenuButton({
    required this.channelId,
    required this.onOpen,
  });

  final String channelId;
  final ValueChanged<AccordMenuEntry> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final state = _watchNotifState(ref, channelId);
    return IconButton(
      tooltip: 'More options',
      icon: Icon(Icons.more_vert, size: 20, color: colors.dirtyWhite),
      onPressed: () => onOpen(
        AccordMenuEntry(
          label: 'Notifications',
          icon: _notifIcon(state),
          subtitle: state.muted ? 'Muted' : _notifLevelLabel(state.level),
          onSelected: () =>
              _showNotificationMenu(context, ref, state, channelId),
        ),
      ),
    );
  }
}

class _MessagePaneState extends ConsumerState<MessagePane> {
  AppLifecycleListener? _readLifecycle;
  bool _readScheduled = false;

  /// The read tracker, server key, and channel this pane shows, kept so
  /// leaving the channel, switching servers, or closing the pane can release
  /// a "mark unread" hold — `ref` can't be used in [dispose].
  ReadStateController? _readTracker;
  String? _readTrackerKey;
  String? _readTrackerChannel;

  void _releaseReadHold() {
    if (_readTrackerChannel case final channelId?) {
      _readTracker?.releaseHold(channelId);
    }
    _readTracker = null;
    _readTrackerKey = null;
    _readTrackerChannel = null;
  }

  void _scheduleRead() {
    if (_readScheduled) return;
    _readScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      if (!mounted) return;
      final key = ref.readActiveServerKey();
      final id = widget.channelId;
      if (key == null || id == null || !isAccordChannelVisible(key, id)) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      markChannelRead(
        ref,
        id,
        serverKey: key,
        fallbackMessageId: widget.channel?.lastMessageId,
      );
    });
  }

  AccordMessage? _replyTo;
  final ScrollController _scroll = ScrollController();

  /// The read position when this channel was opened: the "NEW" divider sits
  /// above the first message newer than this id. Null when nothing was unread.
  String? _unreadFrom;

  void _captureUnreadFrom() {
    final key = ref.readActiveServerKey();
    final channelId = widget.channelId;
    _unreadFrom = key == null || channelId == null
        ? null
        : ref
              .read(readStateControllerProvider(key).notifier)
              .readBefore(channelId);
  }

  /// Built rows by message id, for [_jumpTo].
  final Map<String, BuildContext> _rowContexts = {};

  /// The row a jump just landed on, tinted for a moment.
  String? _highlightedMessageId;
  Timer? _highlightTimer;
  int _jumpGeneration = 0;
  bool _jumping = false;
  MessageVisibility _visibility = const MessageVisibility(
    hiddenMessageIds: {},
    blockedAuthorIds: {},
  );

  static const _highlightDuration = Duration(milliseconds: 2200);

  /// Set to a message id to open that row's inline editor (↑ in the empty
  /// composer edits the current user's last message).
  final _editRequest = ValueNotifier<String?>(null);

  /// Multi-select state for bulk message deletion (gated on `manage_messages`).
  /// Entered via long-press on a message; while active, tapping a row toggles
  /// its membership in [_selectedMessageIds] instead of running row actions.
  bool _selecting = false;
  final Set<String> _selectedMessageIds = {};
  bool _bulkDeleting = false;

  @override
  void initState() {
    super.initState();
    _captureUnreadFrom();
    _scroll.addListener(_onScroll);
    _scheduleConsumePendingJump();
    _readLifecycle = AppLifecycleListener(
      onResume: () {
        _scheduleRead();
        WidgetsBinding.instance.scheduleFrame();
      },
    );
  }

  @override
  void didUpdateWidget(MessagePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Clear any pending reply, selection, or jump highlight when switching
    // channels, and pick up any jump already queued for the new channel.
    if (oldWidget.channelId != widget.channelId) {
      _releaseReadHold();
      _captureUnreadFrom();
      if (_replyTo != null) _replyTo = null;
      if (_selecting || _selectedMessageIds.isNotEmpty) {
        _selecting = false;
        _selectedMessageIds.clear();
      }
      _jumpGeneration++;
      _jumping = false;
      _highlightTimer?.cancel();
      _highlightTimer = null;
      _highlightedMessageId = null;
      _rowContexts.clear();
      _scheduleConsumePendingJump();
    }
  }

  void _enterSelection(String messageId) {
    setState(() {
      _selecting = true;
      _selectedMessageIds
        ..clear()
        ..add(messageId);
    });
  }

  void _toggleSelected(String messageId) {
    setState(() {
      if (!_selectedMessageIds.add(messageId)) {
        _selectedMessageIds.remove(messageId);
      }
      if (_selectedMessageIds.isEmpty) _selecting = false;
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedMessageIds.clear();
    });
  }

  Future<void> _bulkDeleteSelected() async {
    final channelId = widget.channelId;
    if (channelId == null || _selectedMessageIds.isEmpty || _bulkDeleting) {
      return;
    }
    final client = ref.read(
      accordAuthProvider.select(
        (s) => s is AccordAuthLoggedIn ? s.client : null,
      ),
    );
    if (client == null) return;
    final count = _selectedMessageIds.length;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete messages',
      message: 'Delete $count message(s)? This cannot be undone.',
      confirmLabel: 'Delete',
      danger: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _bulkDeleting = true);
    final ids = _selectedMessageIds.toList();
    final ok = await ref
        .read(
          accordMessagesControllerProvider(
            ref.readActiveServerKey() ?? '',
            channelId,
          ).notifier,
        )
        .bulkDelete(client, ids);
    if (!mounted) return;
    setState(() {
      _bulkDeleting = false;
      if (ok) {
        _selecting = false;
        _selectedMessageIds.clear();
      }
    });
  }

  @override
  void dispose() {
    _releaseReadHold();
    _jumpGeneration++;
    _highlightTimer?.cancel();
    _rowContexts.clear();
    _scroll.removeListener(_onScroll);
    _readLifecycle?.dispose();
    _scroll.dispose();
    _editRequest.dispose();
    super.dispose();
  }

  bool get _isTextTimeline {
    final channel = widget.channel;
    if (widget.channelId == null) return false;
    if (channel?.type == 'arcade' || channel?.type == 'forum') return false;
    if (!widget.panel && channel?.type == 'voice') return false;
    return true;
  }

  bool _matchesJump(MessageJump jump) {
    if (!_isTextTimeline || jump.channelId != widget.channelId) return false;
    if (jump.serverKey != null && jump.serverKey != ref.readActiveServerKey()) {
      return false;
    }
    return true;
  }

  void _scheduleConsumePendingJump() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _consumePendingJump();
    });
  }

  void _consumePendingJump() {
    final pending = ref.read(messageJumpProvider);
    if (pending == null || !_matchesJump(pending)) return;
    ref.read(messageJumpProvider.notifier).clear();
    unawaited(_jumpTo(pending.messageId));
  }

  void _highlightMessage(String messageId) {
    _highlightTimer?.cancel();
    setState(() => _highlightedMessageId = messageId);
    _highlightTimer = Timer(_highlightDuration, () {
      if (mounted && _highlightedMessageId == messageId) {
        setState(() => _highlightedMessageId = null);
      }
    });
  }

  List<AccordMessage>? _visibleMessages(String serverKey, String channelId) {
    final loaded = ref.read(
      accordMessagesControllerProvider(serverKey, channelId),
    );
    return loaded == null ? null : _visibility.filter(loaded);
  }

  Future<void> _jumpToPresent() async {
    final channelId = widget.channelId;
    final serverKey = ref.readActiveServerKey();
    final client = ref.accordClient;
    if (channelId == null || serverKey == null || client == null) return;
    _jumpGeneration++;
    _highlightTimer?.cancel();
    _highlightTimer = null;
    if (_highlightedMessageId != null) {
      setState(() => _highlightedMessageId = null);
    }
    await ref
        .read(accordMessagesControllerProvider(serverKey, channelId).notifier)
        .reload(client);
    if (!mounted || widget.channelId != channelId) return;
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  /// Scrolls [messageId] into view and tints it for a moment.
  ///
  /// When [messageId] is older than the currently loaded pagination window,
  /// [AccordMessagesController.ensureMessageLoaded] pages older history in (or
  /// loads an `around` window) before scrolling. Because the list is lazy, a
  /// far-off row isn't built yet: jump proportionally to roughly where it
  /// should be, then step a viewport at a time toward it until its row mounts.
  /// Falls back to opening the message in the thread panel when it is not part
  /// of the main channel timeline (e.g. a thread reply).
  Future<void> _jumpTo(
    String messageId, {
    bool canManageMessages = false,
  }) async {
    final channelId = widget.channelId;
    final serverKey = ref.readActiveServerKey() ?? '';
    if (channelId == null || !_isTextTimeline) return;

    final generation = ++_jumpGeneration;
    bool stillActive() =>
        mounted &&
        generation == _jumpGeneration &&
        widget.channelId == channelId &&
        (ref.readActiveServerKey() ?? '') == serverKey;

    final notifier = ref.read(
      accordMessagesControllerProvider(serverKey, channelId).notifier,
    );
    final loaded = ref.read(
      accordMessagesControllerProvider(serverKey, channelId),
    );
    var inCache = loaded?.any((m) => m.id == messageId) ?? false;

    if (!inCache) {
      final client = ref.accordClient;
      if (client == null) return;
      inCache = await notifier.ensureMessageLoaded(client, messageId);
      if (!mounted || !stillActive()) return;
      if (!inCache) {
        final result = await client.messages.fetch(channelId, messageId);
        if (!mounted || !stillActive()) return;
        if (result.data case final AccordMessage root) {
          showAccordThread(
            context,
            channelId: channelId,
            root: root,
            spaceId: widget.spaceId,
            canManageMessages: canManageMessages,
            onUserTap: widget.onUserTap,
            onUserContextMenu: widget.onUserContextMenu,
          );
        } else {
          showInfoSnack(context, 'That message is unavailable.');
        }
        return;
      }
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      if (!stillActive()) return;
    }

    List<AccordMessage>? visible() => _visibleMessages(serverKey, channelId);
    if ((visible()?.indexWhere((m) => m.id == messageId) ?? -1) < 0) return;

    _jumping = true;
    try {
      var proportional = true;
      for (var attempt = 0; attempt < 60; attempt++) {
        final rowContext = _rowContexts[messageId];
        if (rowContext != null && rowContext.mounted) {
          await Scrollable.ensureVisible(
            rowContext,
            alignment: 0.35,
            duration: const Duration(milliseconds: 160),
          );
          if (!stillActive()) return;
          _highlightMessage(messageId);
          return;
        }
        if (!_scroll.hasClients) {
          WidgetsBinding.instance.scheduleFrame();
          await WidgetsBinding.instance.endOfFrame;
          if (!stillActive()) return;
          continue;
        }
        final list = visible();
        if (list == null || list.isEmpty) return;
        final index = list.indexWhere((m) => m.id == messageId);
        if (index < 0) return;
        final total = list.length;
        final position = _scroll.position;
        double target;
        if (proportional) {
          // `reverse: true`: offset 0 is the newest message, the far end the
          // oldest; the cache lists oldest first.
          target = (1 - (index + 0.5) / total) * position.maxScrollExtent;
          proportional = false;
        } else {
          // Which way from the rows built now? Older rows have lower indexes.
          final built = [
            for (final entry in _rowContexts.entries)
              if (entry.value.mounted) list.indexWhere((m) => m.id == entry.key),
          ].where((i) => i >= 0);
          if (built.isEmpty) return;
          final minBuilt = built.reduce((a, b) => a < b ? a : b);
          final maxBuilt = built.reduce((a, b) => a > b ? a : b);
          final older = index < minBuilt;
          final newer = index > maxBuilt;
          if (!older && !newer) {
            WidgetsBinding.instance.scheduleFrame();
            await WidgetsBinding.instance.endOfFrame;
            if (!stillActive()) return;
            continue;
          }
          final step = position.viewportDimension * 0.9;
          target = position.pixels + (older ? step : -step);
        }
        _scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame;
        if (!stillActive()) return;
      }
    } finally {
      if (generation == _jumpGeneration) _jumping = false;
    }
  }

  /// Opens the inline editor on the newest message the current user sent in
  /// this channel, if one is loaded.
  void _editLastOwnMessage(List<AccordMessage>? messages, String? userId) {
    if (messages == null || userId == null) return;
    final last = messages.lastWhereOrNull(
      (m) =>
          m.authorId == userId &&
          m.webhookId == null &&
          !isSystemMessage(m),
    );
    if (last == null) return;
    // Re-notify even when the same message is asked for twice in a row.
    _editRequest.value = null;
    _editRequest.value = last.id;
  }

  /// Watches for the user scrolling near the top of the history (with
  /// `reverse: true`, that means approaching [maxScrollExtent]) and pages in
  /// older messages. The controller dedupes concurrent calls so we can fire
  /// this aggressively on every scroll tick.
  void _onScroll() {
    final channelId = widget.channelId;
    if (_jumping || channelId == null || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.maxScrollExtent - position.pixels > 240) return;
    final notifier = ref.read(
      accordMessagesControllerProvider(
        ref.readActiveServerKey() ?? '',
        channelId,
      ).notifier,
    );
    if (notifier.isLoadingOlder || !notifier.hasMoreOlder) return;
    final client = ref.read(
      accordAuthProvider.select(
        (s) => s is AccordAuthLoggedIn ? s.client : null,
      ),
    );
    if (client == null) return;
    notifier.loadOlder(client);
  }

  /// What to show where the history would be while there is none.
  ///
  /// A null message list means either "still fetching" or "the fetch failed",
  /// and rendering both as a spinner leaves a failed channel loading forever.
  /// The failed case gets an explanation and a Retry (see `LoadFailed`).
  Widget _historyEmptyState(String channelId) {
    final serverKey = ref.watchActiveServerKey() ?? '';
    if (!ref.watch(messagesLoadFailedProvider(serverKey, channelId))) {
      return const LoadingView();
    }
    return ServerUnreachable(
      title: "Couldn't load messages",
      message: 'Something went wrong fetching this channel’s history.',
      onRetry: () {
        ref
            .read(messagesLoadFailedProvider(serverKey, channelId).notifier)
            .set(false);
        ref.invalidate(accordMessagesControllerProvider(serverKey, channelId));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<MessageJump?>(messageJumpProvider, (previous, next) {
      if (next == null || !_matchesJump(next)) return;
      ref.read(messageJumpProvider.notifier).clear();
      unawaited(_jumpTo(next.messageId));
    });
    final colors = BonfireThemeExtension.of(context);
    final channel = widget.channel;
    final channelId = widget.channelId;
    final spaceId = widget.spaceId;

    if (channelId == null) {
      _releaseReadHold();
      return Container(
        color: colors.background,
        alignment: Alignment.center,
        child: Text(
          'Select a channel',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }

    if (spaceId == null) {
      ref.accordClient?.messages.requireEncryptionFor(channelId);
    }

    final serverKey = ref.watchActiveServerKey();
    if (_readTrackerChannel != null &&
        (_readTrackerKey != serverKey || _readTrackerChannel != channelId)) {
      _releaseReadHold();
    }
    if (serverKey != null) {
      _readTracker = ref.read(readStateControllerProvider(serverKey).notifier);
      _readTrackerKey = serverKey;
      _readTrackerChannel = channelId;
    }
    if (channel?.type == 'arcade' && serverKey != null && spaceId != null) {
      return SpaceArcade(
        key: ValueKey('$serverKey/$spaceId'),
        serverKey: serverKey,
        spaceId: spaceId,
        channelName: channel?.name,
        embedded: true,
      );
    }
    if (serverKey != null) {
      ref.listen(
        readStateControllerProvider(serverKey),
        (_, _) => _scheduleRead(),
      );
      _scheduleRead();
    }

    // In panel mode this pane *is* the voice view's chat panel — delegating
    // back to the voice view would recurse.
    if (!widget.panel && isVoiceChannelType(channel?.type)) {
      return VoiceChannelView(
        channelId: channelId,
        spaceId: spaceId,
        channelName: channel?.name,
      );
    }

    final loadedMessages = ref.watch(
      accordMessagesControllerProvider(
        ref.readActiveServerKey() ?? '',
        channelId,
      ),
    );
    // Messages the user reported, and in a DM everything from an account they
    // blocked, are dropped from their own view — moderation elsewhere is
    // neither instant nor guaranteed (#290).
    final visibility = ref.watchMessageVisibility(
      directMessage: spaceId == null,
    );
    _visibility = visibility;
    final hasMoreNewer = ref
        .read(
          accordMessagesControllerProvider(
            ref.readActiveServerKey() ?? '',
            channelId,
          ).notifier,
        )
        .hasMoreNewer;
    final messages = loadedMessages == null
        ? loadedMessages
        : visibility.filter(loadedMessages);
    final members = spaceId == null
        ? null
        : ref.watch(
            accordMembersControllerProvider(
              ref.readActiveServerKey() ?? '',
              spaceId,
            ),
          );
    final userCache = ref.watch(
      accordUsersControllerProvider(ref.readActiveServerKey() ?? ''),
    );
    final space = spaceId == null
        ? null
        : ref.watch(
            spacesControllerProvider.select(
              (s) => s?.firstWhereOrNull((sp) => sp.id == spaceId),
            ),
          );
    final roles = space?.roles ?? const <AccordRole>[];
    final currentUserId = ref.watchUserId();
    // Our home domain — recognises our own author/mention id when a remote home
    // echoes it back qualified (`me@a.example`) on a federated message.
    final homeDomain = ref.watchHomeDomain();
    final myRoles =
        (currentUserId == null ? null : members?[currentUserId])?.roles ??
        const <String>[];

    final spacePerms = spaceId == null
        ? const <String>{}
        : ref.watchAccordPermissions(space, spaceId);
    final everyoneRoleId = roles
        .where((role) => role.position == 0)
        .map((role) => role.id)
        .firstOrNull;
    final perms = accordEffectiveChannelPermissions(
      permissions: spacePerms,
      channel: channel,
      everyoneRoleId: everyoneRoleId ?? '',
      memberRoleIds: myRoles.toSet(),
      currentUserId: currentUserId ?? '',
    );
    final canManageMessages =
        widget.canManageMessagesOverride ??
        accordHasPermission(perms, AccordPermission.manageMessages);
    final canSend = accordHasPermission(perms, AccordPermission.sendMessages);
    final canMentionEveryone = accordHasPermission(
      perms,
      AccordPermission.mentionEveryone,
    );
    // Slowmode the composer enforces locally between sends. The server is
    // authoritative (its 429 corrects the timer); this only spares the user a
    // round-trip that is bound to fail. Exempt users see no cooldown at all.
    final slowmodeSeconds = effectiveSlowmodeSeconds(
      channel: channel,
      exempt: isSlowmodeExempt(
        channelPermissions: perms,
        isSpaceOwner: currentUserId != null && space?.ownerId == currentUserId,
        isInstanceAdmin: ref.watchIsAdmin(),
      ),
    );
    final suppressEveryone = ref.watch(
      settingsControllerProvider.select((s) => s.suppressEveryone),
    );

    if (channel?.type == 'forum') {
      return Container(
        color: colors.background,
        child: Column(
          children: [
            Container(
              height: 48,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 16, right: 8),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: colors.foreground, width: 1),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.forum, size: 18, color: colors.dirtyWhite),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      channel?.name ?? '',
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ForumChannelView(
                channelId: channelId,
                spaceId: spaceId,
                canPost: canSend || canManageMessages,
                canManageMessages: canManageMessages,
                currentUserId: currentUserId,
              ),
            ),
          ],
        ),
      );
    }

    final panel = widget.panel;
    final childIndexByMessageId = messages == null
        ? const <String, int>{}
        : {
            for (var i = 0; i < messages.length; i++)
              // `reverse: true`: source index 0 is the last rendered row.
              messages[i].id: messages.length - 1 - i,
          };
    // Reply previews look their target up here rather than scanning the list
    // per row. Built from the unfiltered cache so a reply to a hidden
    // (blocked/reported) message still previews what it answers.
    final messagesById = {
      for (final m in loadedMessages ?? const <AccordMessage>[]) m.id: m,
    };

    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        // In panel mode the pane sits beside the video grid, so it needs a
        // divider on its leading edge too.
        border: panel
            ? Border(left: BorderSide(color: colors.foreground, width: 1))
            : null,
      ),
      child: Column(
        children: [
          Container(
            height: panel ? 44 : 48,
            alignment: Alignment.centerLeft,
            padding: EdgeInsets.only(
              left: panel ? 12 : 16,
              right: panel ? 4 : 8,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: colors.foreground, width: 1),
              ),
            ),
            child: _selecting
                ? Row(
                    children: [
                      IconButton(
                        tooltip: 'Cancel',
                        onPressed: _bulkDeleting ? null : _exitSelection,
                        icon: Icon(
                          Icons.close,
                          size: 18,
                          color: colors.dirtyWhite,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '${_selectedMessageIds.length} selected',
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _bulkDeleting || _selectedMessageIds.isEmpty
                            ? null
                            : _bulkDeleteSelected,
                        icon: _bulkDeleting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: Theme.of(context).colorScheme.error,
                              ),
                        label: Text(
                          'Delete',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final compact =
                          widget.onCompactHeaderMenu != null &&
                          constraints.maxWidth < _compactHeaderWidth;
                      return Row(
                        children: [
                          if (widget.headerLeading != null)
                            widget.headerLeading!
                          else ...[
                            Icon(
                              panel
                                  ? Icons.chat_bubble_outline
                                  : channel?.type == 'announcement'
                                  ? Icons.campaign
                                  : Icons.tag,
                              size: panel ? 16 : 18,
                              color: colors.dirtyWhite,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child:
                                widget.headerTitle ??
                                Text(
                                  panel
                                      ? (widget.panelTitle ??
                                            channel?.name ??
                                            'Chat')
                                      : channel?.name ?? '',
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                          ),
                          if (compact)
                            _CompactHeaderMenuButton(
                              channelId: channelId,
                              onOpen: (notifications) =>
                                  widget.onCompactHeaderMenu!([
                                    AccordMenuEntry(
                                      label: 'Pinned messages',
                                      icon: Icons.push_pin_outlined,
                                      onSelected: () => showPinnedMessages(
                                        context,
                                        channelId: channelId,
                                        spaceId: spaceId,
                                        canManage: canManageMessages,
                                        onUserTap: widget.onUserTap,
                                        onUserContextMenu:
                                            widget.onUserContextMenu,
                                        onJump: (message) => _jumpTo(
                                          message.id,
                                          canManageMessages: canManageMessages,
                                        ),
                                      ),
                                    ),
                                    notifications,
                                    if (spaceId == null &&
                                        ref.accordClient?.encryption != null)
                                      AccordMenuEntry(
                                        label: 'Encryption & backup',
                                        icon: Icons.lock_outline,
                                        subtitle:
                                            'Verify keys, manage devices and backups',
                                        onSelected: () =>
                                            showPrivateChatSecurity(
                                              context,
                                              ref.accordClient!.encryption!,
                                              channelId,
                                            ),
                                      ),
                                  ]),
                            )
                          else ...[
                            ...widget.headerActions,
                            if (spaceId == null &&
                                ref.accordClient?.encryption != null)
                              IconButton(
                                tooltip:
                                    'End-to-end encryption and identity backup',
                                icon: const Icon(Icons.lock_outline, size: 18),
                                onPressed: () => showPrivateChatSecurity(
                                  context,
                                  ref.accordClient!.encryption!,
                                  channelId,
                                ),
                              ),
                            IconButton(
                              tooltip: 'Pinned messages',
                              onPressed: () => showPinnedMessages(
                                context,
                                channelId: channelId,
                                spaceId: spaceId,
                                canManage: canManageMessages,
                                onUserTap: widget.onUserTap,
                                onUserContextMenu: widget.onUserContextMenu,
                                onJump: (message) => _jumpTo(
                                  message.id,
                                  canManageMessages: canManageMessages,
                                ),
                              ),
                              icon: Icon(
                                Icons.push_pin_outlined,
                                size: 18,
                                color: colors.dirtyWhite,
                              ),
                            ),
                            _MuteButton(channelId: channelId),
                          ],
                          if (panel && widget.onClosePanel != null)
                            IconButton(
                              tooltip: 'Close chat',
                              onPressed: widget.onClosePanel,
                              icon: Icon(
                                Icons.close,
                                size: 18,
                                color: colors.dirtyWhite,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
          if (spaceId == null && !panel) const PrivateChatSetupBanner(),
          Expanded(
            child: messages == null
                ? _historyEmptyState(channelId)
                : messages.isEmpty
                ? Center(
                    child: Text(
                      'No messages yet',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: EdgeInsets.symmetric(
                      horizontal: panel ? 10 : 16,
                      vertical: panel ? 8 : 12,
                    ),
                    // One extra slot at the top of history (rendered last
                    // under `reverse: true`) shows a spinner while older
                    // pages load and a "Beginning of channel" hint once we
                    // hit the start of history.
                    itemCount: messages.length + 1,
                    // Lets the sliver *move* a keyed row to its new index
                    // rather than tearing its element down and rebuilding
                    // it there. Without this the ValueKeys below only stop
                    // rows adopting each other's state — every row would
                    // still be recreated (losing an open editor, and
                    // unmounting a row mid-dialog) each time the list
                    // shifted. See #198.
                    findChildIndexCallback: (key) {
                      if (key is! MessageRowKey) return null;
                      return childIndexByMessageId[key.messageId];
                    },
                    itemBuilder: (context, index) {
                      if (index == messages.length) {
                        return _OlderHistoryHeader(channelId: channelId);
                      }
                      final messageIndex = messages.length - 1 - index;
                      final message = messages[messageIndex];
                      // Group with the previous (older) message when it's
                      // from the same author, this message isn't a reply,
                      // and the two are close together in time. Grouped
                      // rows drop the repeated avatar/name/timestamp header.
                      final prev = messageIndex > 0
                          ? messages[messageIndex - 1]
                          : null;
                      final grouped = _isGrouped(
                        previous: prev,
                        current: message,
                      );
                      final author = members?[message.authorId];
                      // Members only loads the first page; backfill authors
                      // outside it from the on-demand user cache.
                      AccordUser? authorUser;
                      if (author == null) {
                        authorUser = userCache[message.authorId];
                        if (authorUser == null) {
                          ref
                              .read(
                                accordUsersControllerProvider(
                                  ref.readActiveServerKey() ?? '',
                                ).notifier,
                              )
                              .ensure(message.authorId);
                        }
                      }
                      final colorRole = author == null
                          ? null
                          : memberColorRole(author, roles);
                      final uid = currentUserId;
                      final isOwn =
                          uid != null &&
                          isSameUser(
                            message.authorId,
                            uid,
                            localDomain: homeDomain,
                          );
                      final mentionsMe =
                          !isOwn &&
                          uid != null &&
                          MessageNotificationGate.countsAsMention(
                            mentionsMe: _mentionsSelf(
                              message,
                              uid,
                              homeDomain,
                              myRoles,
                            ),
                            mentionEveryone: message.mentionEveryone,
                            suppressEveryone: suppressEveryone,
                          );
                      final row = _MessageRow(
                        // Keyed by message id, not list position. Under
                        // `reverse: true` every index shifts when a message
                        // arrives, so without a key Flutter re-binds a live
                        // _MessageRowState to a *different* message — and
                        // any dialog it had open (delete confirm, emoji
                        // picker) would then act on the wrong one. See #198.
                        key: ValueKey(message.id),
                        message: message,
                        grouped: grouped,
                        narrow: panel,
                        editRequest: _editRequest,
                        rowRegistry: _rowContexts,
                        highlighted: _highlightedMessageId == message.id,
                        onJumpToMessage: (id) => _jumpTo(
                          id,
                          canManageMessages: canManageMessages,
                        ),
                        author: author,
                        authorUser: authorUser,
                        nameColor: colorRole == null
                            ? null
                            : accordRoleColor(colorRole.color),
                        channelId: channelId,
                        spaceId: spaceId,
                        isOwn: isOwn,
                        mentionsMe: mentionsMe,
                        canManageMessages: canManageMessages,
                        onUserTap: widget.onUserTap,
                        onUserContextMenu: widget.onUserContextMenu,
                        selecting: _selecting,
                        selected: _selectedMessageIds.contains(message.id),
                        onLongPressSelect: canManageMessages
                            ? () => _enterSelection(message.id)
                            : null,
                        onToggleSelected: () => _toggleSelected(message.id),
                        messagesById: messagesById,
                        onReply: () => setState(() => _replyTo = message),
                      );
                      return withMessageDividers(
                        row,
                        key: MessageRowKey(message.id),
                        previous: prev,
                        message: message,
                        unreadFrom: _unreadFrom,
                      );
                    },
                  ),
          ),
          if (hasMoreNewer)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: colors.foreground,
                border: Border(
                  top: BorderSide(
                    color: colors.darkGray.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.history, size: 16, color: colors.dirtyWhite),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Viewing older messages',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: colors.dirtyWhite,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _jumpToPresent,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('Jump to present'),
                  ),
                ],
              ),
            ),
          _TypingIndicator(channelId: channelId, spaceId: spaceId),
          OnboardingAnchor(
            anchor: OnboardingAnchorId.messageComposer,
            child: _Composer(
              channelId: channelId,
              channelName: panel
                  ? (widget.panelTitle ?? channel?.name)
                  : channel?.name,
              hint: widget.composerHint,
              spaceId: spaceId,
              canMentionEveryone: canMentionEveryone,
              slowmodeSeconds: slowmodeSeconds,
              replyingTo: _replyTo,
              replyName: _replyTo == null
                  ? null
                  : accordMessageAuthorName(
                      _replyTo!,
                      member: members?[_replyTo!.authorId],
                      user: userCache[_replyTo!.authorId],
                      ensure: ref
                          .read(
                            accordUsersControllerProvider(
                              ref.readActiveServerKey() ?? '',
                            ).notifier,
                          )
                          .ensure,
                    ),
              onCancelReply: () => setState(() => _replyTo = null),
              onEditLastMessage: () =>
                  _editLastOwnMessage(loadedMessages, currentUserId),
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether [message] mentions the local user [uid] (directly or via one of
/// their [myRoles]). A federated mention of us is qualified to our [homeDomain]
/// (`uid@homeDomain`), so direct mentions match through [isSameUser] rather than
/// a bare equality. `@everyone` is handled by the caller.
bool _mentionsSelf(
  AccordMessage message,
  String uid,
  String? homeDomain,
  List<String> myRoles,
) =>
    message.mentions.any((m) => isSameUser(m, uid, localDomain: homeDomain)) ||
    message.mentionRoles.any(myRoles.contains);

/// How close in time two consecutive same-author messages must be to collapse
/// into a single group (matching the reference client's denser layout).
const Duration _messageGroupWindow = Duration(minutes: 7);

/// Whether [current] should render as a continuation of [previous] — same
/// author, not a reply, and within [_messageGroupWindow]. Grouped rows hide the
/// repeated avatar/name/timestamp header.
bool _isGrouped({
  required AccordMessage? previous,
  required AccordMessage current,
}) {
  if (previous == null) return false;
  if (isSystemMessage(previous) || isSystemMessage(current)) return false;
  if (previous.authorId != current.authorId) return false;
  if (previous.webhookId != current.webhookId) return false;
  if (previous.webhookAuthorName != current.webhookAuthorName) return false;
  if (previous.webhookAuthorAvatar != current.webhookAuthorAvatar) return false;
  if (current.replyTo != null) return false;
  if (current.interaction != null) return false;
  if (isEphemeralMessage(current) || isEphemeralMessage(previous)) return false;
  final t0 = parseServerTimestamp(previous.timestamp);
  final t1 = parseServerTimestamp(current.timestamp);
  if (t0 == null || t1 == null) return false;
  if (!_isSameLocalDay(t0.toLocal(), t1.toLocal())) return false;
  return t1.difference(t0).abs() < _messageGroupWindow;
}

/// A thin "X is typing…" line above the composer, resolving typing user IDs to
/// names via the space's member cache.
class _TypingIndicator extends ConsumerWidget {
  const _TypingIndicator({required this.channelId, required this.spaceId});

  final String channelId;
  final String? spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final typing = ref.watch(
      typingControllerProvider(ref.readActiveServerKey() ?? '', channelId),
    );
    final members = spaceId == null
        ? null
        : ref.watch(
            accordMembersControllerProvider(
              ref.readActiveServerKey() ?? '',
              spaceId!,
            ),
          );
    final userCache = ref.watch(
      accordUsersControllerProvider(ref.readActiveServerKey() ?? ''),
    );

    String nameFor(String userId) {
      final member = members?[userId];
      if (member != null) return accordMemberName(member, fallback: 'Someone');
      final user = userCache[userId];
      if (user != null) return accordUserName(user, fallback: 'Someone');
      ref
          .read(
            accordUsersControllerProvider(
              ref.readActiveServerKey() ?? '',
            ).notifier,
          )
          .ensure(userId);
      return 'Someone';
    }

    String? label;
    if (typing.length == 1) {
      label = '${nameFor(typing.first)} is typing…';
    } else if (typing.length == 2) {
      label = '${nameFor(typing[0])} and ${nameFor(typing[1])} are typing…';
    } else if (typing.length > 2) {
      label = 'Several people are typing…';
    }

    return SizedBox(
      height: 20,
      child: label == null
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium!.copyWith(color: colors.gray),
                ),
              ),
            ),
    );
  }
}
