part of 'message_pane.dart';

class _MessageRow extends ConsumerStatefulWidget {
  const _MessageRow({
    super.key,
    required this.message,
    required this.channelId,
    required this.spaceId,
    required this.isOwn,
    required this.mentionsMe,
    required this.canManageMessages,
    required this.onReply,
    required this.selecting,
    required this.selected,
    required this.onToggleSelected,
    required this.messagesById,
    this.onLongPressSelect,
    this.grouped = false,
    this.narrow = false,
    this.author,
    this.authorUser,
    this.nameColor,
    this.onUserTap,
    this.onUserContextMenu,
    this.editRequest,
    this.rowRegistry,
    this.highlighted = false,
    this.onJumpToMessage,
  });

  final AccordMessage message;
  final String channelId;

  /// Where the pane finds a built row's context by message id, to scroll a
  /// "jump to message" target into view. See `_MessagePaneState._jumpTo`.
  final Map<String, BuildContext>? rowRegistry;

  /// Tinted briefly after a jump-to-message lands on this row.
  final bool highlighted;

  /// Scrolls the pane to a referenced message id (for replies and pin notices).
  final ValueChanged<String>? onJumpToMessage;
  /// The pane asks a row to open its inline editor by setting this to the
  /// row's message id (↑ in the empty composer edits your last message).
  final ValueListenable<String?>? editRequest;

  /// Whether this message continues a group from the same author (see
  /// [_isGrouped]). Grouped rows hide the avatar/name/timestamp header and show
  /// the timestamp in the avatar gutter on hover instead.
  final bool grouped;

  /// Whether the row is rendered in a narrow column (the voice channel's chat
  /// panel). An inline hover action bar reserves its full width even while
  /// invisible, which in a ~340px panel would leave the message itself a few
  /// dozen pixels; a narrow row floats the same bar over its top-right corner
  /// instead. Everything else about the row is unchanged.
  final bool narrow;

  /// Whether the current user can pin/unpin in this channel.
  final bool canManageMessages;

  /// Starts a reply to this message (sets the composer's reply target).
  final VoidCallback onReply;

  /// The space this message belongs to, for opening the author's profile
  /// popout. `null` in contexts without a space (e.g. DMs), which use
  /// [onUserTap]/[onUserContextMenu] instead.
  final String? spaceId;

  /// Whether this message belongs to the current user (gates edit/delete).
  final bool isOwn;

  /// Whether the current user is mentioned by this message (drives highlight).
  final bool mentionsMe;

  /// Whether the pane is in bulk-select mode. While true the row hides its
  /// hover actions, shows a selection checkbox, and a tap toggles selection.
  final bool selecting;

  /// Whether this message is currently selected for bulk deletion.
  final bool selected;

  /// Toggles this message's selection (used while [selecting]).
  final VoidCallback onToggleSelected;

  /// The channel's loaded messages by id, built once per pane build, so the
  /// reply preview finds its target without scanning the list per row.
  final Map<String, AccordMessage> messagesById;

  /// Enters bulk-select mode with this message selected. Null when the current
  /// user lacks `manage_messages` (long-press then does nothing).
  final VoidCallback? onLongPressSelect;

  /// The resolved member for [AccordMessage.authorId], if the space's member
  /// cache has loaded. `null` falls back to [authorUser], then the raw ID.
  final AccordMember? author;

  /// The author resolved from the on-demand user cache, used when the author
  /// isn't in the space's loaded member page. `null` falls back to the raw ID.
  final AccordUser? authorUser;

  /// The author's highest colored-role color, or null for the default color.
  final Color? nameColor;

  /// Account-level user interactions used by DM panes, where no space member
  /// popout exists. Space rows continue to use the member popout directly.
  final ValueChanged<AccordUser>? onUserTap;
  final void Function(AccordUser user, Offset? globalPosition)?
  onUserContextMenu;

  @override
  ConsumerState<_MessageRow> createState() => _MessageRowState();
}

class _MessageRowState extends ConsumerState<_MessageRow> {
  /// Hover drives only the action bar and the gutter clock. It is a notifier,
  /// not state: rebuilding the whole row on every hover change rebuilt the
  /// selectable text, which drops its selection and closes the Copy menu the
  /// moment the pointer moves from the text onto that menu.
  final _hover = ValueNotifier<bool>(false);

  /// Whether the row's "⋯" actions menu is open. Only meaningful when [narrow],
  /// where the action bar is mounted on hover alone — see [_menuStateChanged].
  bool _menuOpen = false;
  bool _editing = false;
  bool _busy = false;
  TextEditingController? _editController;

  /// Focus of the inline editor, so Enter saves, Shift+Enter breaks the line
  /// and Escape cancels — a multi-line field's own `onSubmitted` never fires.
  FocusNode? _editFocus;

  @override
  void initState() {
    super.initState();
    widget.editRequest?.addListener(_onEditRequest);
    widget.rowRegistry?[widget.message.id] = context;
  }

  @override
  void didUpdateWidget(_MessageRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editRequest != widget.editRequest) {
      oldWidget.editRequest?.removeListener(_onEditRequest);
      widget.editRequest?.addListener(_onEditRequest);
    }
    if (oldWidget.message.id != widget.message.id ||
        oldWidget.rowRegistry != widget.rowRegistry) {
      _unregister(oldWidget);
      widget.rowRegistry?[widget.message.id] = context;
    }
  }

  void _unregister(_MessageRow of) {
    final registry = of.rowRegistry;
    if (registry != null && identical(registry[of.message.id], context)) {
      registry.remove(of.message.id);
    }
  }

  void _onEditRequest() {
    final message = _message;
    if (widget.editRequest?.value != message.id) return;
    if (_editing ||
        !widget.isOwn ||
        widget.selecting ||
        isSystemMessage(message)) {
      return;
    }
    _startEdit(message);
  }

  /// The message the inline editor was opened on. The edit is committed against
  /// this id rather than the currently-bound one, so an in-progress edit can
  /// never be saved onto a neighbouring message.
  String? _editingMessageId;

  /// The message this row is currently bound to.
  ///
  /// Only ever read synchronously — during `build`, or at the very top of a
  /// handler. **Never read it after an `await`**: a [State] outlives the widget
  /// it was built from, so while a dialog/picker is open this row can be re-bound
  /// to a different message (the `mounted` guard does not catch that, the State
  /// really is still mounted). Every async handler therefore takes the id it
  /// captured up front. See #198.
  AccordMessage get _message => widget.message;

  @override
  void dispose() {
    _hover.dispose();
    widget.editRequest?.removeListener(_onEditRequest);
    _unregister(widget);
    _editController?.dispose();
    _editFocus?.dispose();
    super.dispose();
  }

  // Bare HH:MM. Used in the grouped-message gutter, a fixed narrow slot where a
  // full date wouldn't fit (grouped rows are within minutes of their header).
  String get _clock => messageClockFromIso(_message.timestamp);

  // The header time is date-aware so a message from days ago isn't mistaken for
  // a recent one: today shows just the time, yesterday is prefixed, earlier this
  // week shows the weekday, last week is explicitly prefixed, and older messages
  // get the calendar date. intl isn't a dependency, so this is formatted by hand.
  String get _time => messageTimeFromIso(_message.timestamp);

  // Full timestamp shown in the tooltip, e.g. "Monday, 5 June 2026 at 14:30".
  String get _fullTime => messageTimestampFromIso(_message.timestamp);

  /// Per-message webhook name → nickname → user display name → username →
  /// "Unknown". Falls back to the on-demand user cache when the author isn't
  /// in the loaded member page, and never shows the raw snowflake ID (the user
  /// controller fetches asynchronously — by the next rebuild a real name
  /// resolves; "Unknown" is the brief gap).
  String get _authorName => accordMessageAuthorName(
    _message,
    member: widget.author,
    user: widget.authorUser,
  );

  String get _initial => accordInitial(_authorName);

  /// The home domain of a remote (federated) author, or null when local. Drives
  /// the federated-origin badge so remote authors are visually distinguishable.
  String? get _authorOrigin =>
      accordMemberOrigin(widget.author) ??
      accordUserOrigin(widget.authorUser) ??
      _message.origin;

  AccordClient? get _client => ref.accordClient;

  void _startEdit(AccordMessage message) {
    setState(() {
      _editing = true;
      _editingMessageId = message.id;
      _editController = TextEditingController(text: message.content)
        // Caret at the end, where an edit usually continues.
        ..selection = TextSelection.collapsed(offset: message.content.length);
      _editFocus?.dispose();
      _editFocus = FocusNode(onKeyEvent: _onEditKey);
    });
    // `autofocus` yields when something else (the composer, after ↑) already
    // holds focus; take it once the field exists, so Enter/Escape and typing
    // go to the editor and not to the composer underneath.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing) _editFocus?.requestFocus();
    });
  }

  void _cancelEdit() {
    setState(() {
      _editing = false;
      _editingMessageId = null;
      _editController?.dispose();
      _editController = null;
      _editFocus?.dispose();
      _editFocus = null;
    });
  }

  /// Enter saves, Shift+Enter inserts a newline, Escape cancels. On Linux
  /// Shift+Enter is left to GTK, which inserts the newline itself (see
  /// [composerUsesNativeNewlines]).
  KeyEventResult _onEditKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final controller = _editController;
    if (controller == null) return KeyEventResult.ignored;
    final mods = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent && !_busy) _cancelEdit();
      return KeyEventResult.handled;
    }
    final composing = controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (isShiftEnterChord(event, mods)) {
      if (composerUsesNativeNewlines) return KeyEventResult.ignored;
      controller.value = insertAtSelection(controller.value, '\n');
      return KeyEventResult.handled;
    }
    if (isPlainEnter(event, mods)) {
      if (event is KeyDownEvent) _saveEdit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _saveEdit() async {
    final client = _client;
    final raw = _editController?.text ?? '';
    // Edits convert emoticons too, matching the send path — otherwise fixing a
    // typo would silently downgrade an already-converted glyph back to ASCII.
    final text =
        ref.read(settingsControllerProvider.select((s) => s.convertEmoticons))
        ? applyEmoticons(raw)
        : raw;
    // Commit against the message the editor was opened on, captured before the
    // round-trip.
    final messageId = _editingMessageId ?? _message.id;
    if (client == null || text.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    final ok = await ref
        .read(
          accordMessagesControllerProvider(
            ref.readActiveServerKey() ?? '',
            widget.channelId,
          ).notifier,
        )
        .edit(client, messageId, text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _cancelEdit();
  }

  void _openPopout(String authorId) {
    final spaceId = widget.spaceId;
    if (spaceId != null) {
      showAccordMemberPopout(context, spaceId: spaceId, userId: authorId);
      return;
    }
    final user = widget.authorUser;
    if (user != null) widget.onUserTap?.call(user);
  }

  void _openUserMenu([Offset? position]) {
    final user = widget.author?.user ?? widget.authorUser;
    if (user == null) return;
    widget.onUserContextMenu?.call(user, position);
  }

  /// Opens a popup listing the users who added [reaction], lazy-loaded.
  void _showReactors(String messageId, AccordReaction reaction) {
    showDialog<void>(
      context: context,
      builder: (_) => _ReactorsDialog(
        channelId: widget.channelId,
        messageId: messageId,
        emojiName: reaction.emoji['name']?.toString() ?? '',
        emojiId: reaction.emoji['id']?.toString(),
      ),
    );
  }

  Future<void> _toggleReaction(
    String messageId,
    String emojiName, {
    String? emojiId,
  }) async {
    final client = _client;
    if (client == null) return;
    // The optimistic badge is rolled back on failure; without this the reaction
    // just vanishes again with no explanation (#306).
    final error = await ref
        .read(
          accordMessagesControllerProvider(
            ref.readActiveServerKey() ?? '',
            widget.channelId,
          ).notifier,
        )
        .toggleReaction(client, messageId, emojiName, emojiId: emojiId);
    if (error != null && mounted) showInfoSnack(context, error);
  }

  Future<void> _toggleSuperReaction(String messageId, String emoji) async {
    final client = _client;
    if (client == null) return;
    final error = await ref
        .read(
          accordMessagesControllerProvider(
            ref.readActiveServerKey() ?? '',
            widget.channelId,
          ).notifier,
        )
        .toggleSuperReaction(client, messageId, emoji);
    if (error != null && mounted) showInfoSnack(context, error);
  }

  Future<void> _openReactionPicker(
    String messageId, {
    bool superReaction = false,
  }) async {
    final pick = await showAccordEmojiPicker(
      context,
      spaceId: widget.spaceId,
      allowSuperReaction: true,
      initialSuperReaction: superReaction,
    );
    if (pick == null || !mounted) return;
    if (pick.superReaction) {
      final token = pick.id == null
          ? (pick.char.isNotEmpty ? pick.char : resolveEmojiGlyph(pick.name))
          : '${pick.name}:${pick.id}';
      await _toggleSuperReaction(messageId, token);
      return;
    }
    await _toggleReaction(messageId, pick.reactionName, emojiId: pick.id);
  }

  Future<void> _togglePin(String messageId, {required bool pinned}) async {
    final client = _client;
    if (client == null) return;
    final controller = ref.read(
      accordMessagesControllerProvider(
        ref.readActiveServerKey() ?? '',
        widget.channelId,
      ).notifier,
    );
    // As with reactions: the pin marker flips back on failure, so the reason has
    // to be reported or the action reads as a no-op (#306).
    final error = pinned
        ? await controller.unpin(client, messageId)
        : await controller.pin(client, messageId);
    if (error != null && mounted) showInfoSnack(context, error);
  }

  /// Keeps the floating action bar mounted for as long as its menu is open.
  ///
  /// When [_MessageRow.narrow] the bar is only built while the row is hovered,
  /// but opening a [PopupMenuButton] pushes a modal barrier that ends the hover
  /// — which unmounted the button mid-menu, and Flutter drops the selection
  /// when the button is gone (`if (!mounted) return` in `showButtonMenu`).
  /// Every item in that menu (delete, edit, pin, report) silently did nothing
  /// in the voice channel's chat panel as a result.
  void _menuStateChanged(bool open) {
    if (!mounted) return;
    setState(() => _menuOpen = open);
  }

  Future<void> _delete(
    AccordMessage message, {
    required String authorName,
  }) async {
    final client = _client;
    if (client == null || _busy) return;
    // Holding Shift while choosing Delete skips confirmation on desktop
    // pointer platforms; touch devices always confirm.
    final skipConfirm =
        isDesktopDeletePlatform(Theme.of(context).platform) &&
        HardwareKeyboard.instance.isShiftPressed;
    final confirmed =
        skipConfirm ||
        await showDeleteMessageDialog(
              context,
              message: message,
              authorName: authorName,
              timestamp: messageTimestampFromIso(message.timestamp),
            ) ==
            true;
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    final ok = await ref
        .read(
          accordMessagesControllerProvider(
            ref.readActiveServerKey() ?? '',
            widget.channelId,
          ).notifier,
        )
        .delete(client, message.id);
    if (!mounted) return;
    // Row disappears on success; if it failed we re-enable and say so, rather
    // than leaving the message sitting there as if nothing had been asked.
    setState(() => _busy = false);
    if (!ok) showInfoSnack(context, 'Failed to delete message');
  }

  Future<void> _blockFiles(AccordMessage message) async {
    final client = ref.accordClient;
    if (client == null) return;
    final removed = await showBlockAttachmentDialog(
      context,
      client: client,
      message: message,
      isInstanceAdmin: ref.readIsAdmin(),
      stillActive: () => mounted && identical(ref.accordClient, client),
    );
    if (mounted && removed == true && identical(ref.accordClient, client)) {
      ref
          .read(
            accordMessagesControllerProvider(
              ref.readActiveServerKey() ?? '',
              widget.channelId,
            ).notifier,
          )
          .removeMessage(message.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BonfireThemeExtension.of(context);
    // Captured once so every callback this build hands out targets the message
    // that was rendered, never whatever `widget.message` happens to be by the
    // time the callback runs.
    final message = _message;
    // Compact density tightens vertical spacing and shrinks the avatar gutter.
    final compact = ref.watch(
      settingsControllerProvider.select((s) => s.compactMode),
    );
    final topGap = widget.grouped
        ? (compact ? 0.0 : 1.0)
        : (compact ? 3.0 : 6.0);
    final bottomGap = compact ? 3.0 : 6.0;
    final avatarRadius = compact ? 14.0 : 18.0;
    final gutter = compact ? 8.0 : 12.0;
    final cdnUrl = ref.watchCdnUrl();
    // Attachments AutoMod is holding back (or refused) on this message — ours
    // only; the tracker is fed by our own 202s and uploader-only events.
    final pendingUploads = ref.watch(
      pendingUploadsControllerProvider(
        ref.watchActiveServerKey() ?? '',
      ).select((s) => s.forMessage(message.id)),
    );
    final avatarUrl = accordMessageAuthorAvatarUrl(
      message,
      member: widget.author,
      user: widget.authorUser,
      cdnUrl: cdnUrl,
    );
    final avatarBg = accordAvatarColor(
      widget.author?.user ?? widget.authorUser,
      message.authorId,
    );
    final tappable =
        widget.spaceId != null ||
        (widget.authorUser != null && widget.onUserTap != null);
    final userMenuEnabled =
        widget.onUserContextMenu != null &&
        (widget.author?.user != null || widget.authorUser != null);
    void openPopout() => _openPopout(message.authorId);
    final activeServerKey = ref.watchActiveServerKey() ?? '';
    final ephemeral = isEphemeralMessage(message);
    final isGuest = ref.watchIsGuest();
    final canForward = isMessageForwardable(message, isGuest: isGuest);
    final linkSpaceId = message.id.isNotEmpty ? widget.spaceId : null;
    // Hover actions are mouse-driven and have no affordance on touch, where
    // `Opacity` would still reserve their width and squeeze the message content
    // into a narrow column. Omit them on mobile so the content uses the full
    // row width. On desktop they render inline at the end of the row, or —
    // when [narrow] — floated over it (see [_FloatingActionsOverlay]).
    final canEndPoll = switch (message.poll) {
      final poll? =>
        !poll.isClosedAt(DateTime.now()) &&
            (widget.isOwn || widget.canManageMessages),
      null => false,
    };
    final authorName = _authorName;
    final desktopLayout = shouldUseDesktopLayout(context);
    final showHoverActions =
        !(_editing || widget.selecting || ephemeral || !desktopLayout);
    Widget hoverActionsFor(bool hovered) => _HoverActions(
      // Floated (see below), the bar is only built while hovered, so it
      // doesn't need to fade itself out.
      visible: widget.narrow || hovered,
      onReact: () => _openReactionPicker(message.id),
      onReply: widget.onReply,
      onThread: () => _openThread(message),
      onForward: canForward ? () => _forward(message) : null,
      onCopyLink: linkSpaceId != null
          ? () => _copyMessageLink(linkSpaceId, message)
          : null,
      canEdit: widget.isOwn && !isSystemMessage(message),
      canDelete: widget.isOwn || widget.canManageMessages,
      canPin: widget.canManageMessages,
      canReport: !widget.isOwn,
      pinned: message.pinned,
      onEdit: () => _startEdit(message),
      onDelete: () => _delete(message, authorName: authorName),
      onEndPoll: canEndPoll ? () => _endPoll(message.id) : null,
      onBlock:
          (widget.canManageMessages || ref.readIsAdmin()) &&
              message.attachments.isNotEmpty &&
              (message.spaceId != null || ref.readIsAdmin())
          ? () => _blockFiles(message)
          : null,
      onTogglePin: () => _togglePin(message.id, pinned: message.pinned),
      onMarkUnread: () => _markUnread(message),
      onReport: () => _report(message),
      onMenuStateChanged: _menuStateChanged,
    );
    final rowContent = MessageTextMenuScope(
      onContextMenu: _onTextContextMenu,
      child: GestureDetector(
        // Opaque so the whole row is hit-testable: on mobile a plain-text
        // message renders as a bare RichText with no recognisers, and the
        // surrounding Container is transparent, so with the default
        // `deferToChild` a long-press over the text hits nothing and never
        // fires. Only the avatar (which paints a background) responded before.
        behavior: HitTestBehavior.opaque,
        onLongPressStart: widget.selecting || ephemeral
            ? null
            : (d) => _showActionsMenu(message, d.globalPosition),
        onSecondaryTapUp: widget.selecting || ephemeral
            ? null
            : (d) => _showActionsMenu(message, d.globalPosition),
        onTap: widget.selecting ? widget.onToggleSelected : null,
        child: ValueListenableBuilder<bool>(
          valueListenable: _hover,
          builder: (_, hovered, child) => Container(
            padding: widget.mentionsMe
                ? EdgeInsets.fromLTRB(13, topGap, 6, bottomGap)
                : EdgeInsets.only(top: topGap, bottom: bottomGap),
            decoration: widget.selected
                ? BoxDecoration(color: colors.primary.withValues(alpha: 0.14))
                : widget.highlighted
                ? BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.22),
                    border: widget.mentionsMe
                        ? Border(
                            left: BorderSide(color: colors.primary, width: 3),
                          )
                        : null,
                  )
                : widget.mentionsMe
                ? BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.08),
                    border: Border(
                      left: BorderSide(color: colors.primary, width: 3),
                    ),
                  )
                : hovered && desktopLayout
                ? BoxDecoration(
                    color: Color.lerp(colors.background, colors.darkGray, 0.18),
                  )
                : const BoxDecoration(),
            child: child,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.selecting) ...[
                Checkbox(
                  value: widget.selected,
                  onChanged: (_) => widget.onToggleSelected(),
                ),
                const SizedBox(width: 4),
              ],
              if (widget.grouped)
                ValueListenableBuilder<bool>(
                  valueListenable: _hover,
                  builder: (_, hovered, _) => _GutterTimestamp(
                    width: avatarRadius * 2,
                    visible: hovered,
                    clock: _clock,
                    fullTime: _fullTime,
                  ),
                )
              else
                _MaybeTappable(
                  enabled: tappable,
                  onTap: openPopout,
                  onLongPressStart: userMenuEnabled
                      ? (d) => _openUserMenu(d.globalPosition)
                      : null,
                  onSecondaryTapUp: userMenuEnabled
                      ? (d) => _openUserMenu(d.globalPosition)
                      : null,
                  child: AccordMemberAvatar(
                    avatarUrl: avatarUrl,
                    initial: _initial,
                    radius: avatarRadius,
                    backgroundColor: avatarBg,
                    initialStyle: theme.textTheme.titleSmall,
                  ),
                ),
              SizedBox(width: gutter),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.spaceId == null && message.type == 'default')
                      Text(
                        message.isEncrypted
                            ? (message.encryptionError == null
                                  ? 'End-to-end encrypted'
                                  : 'Encryption could not be verified')
                            : 'Unencrypted history',
                        style: theme.textTheme.labelSmall,
                      ),
                    if (message.replyTo != null)
                      _buildReplyPreview(message, colors),
                    if (message.interaction case final interaction?)
                      MessageInteractionHeader(
                        interaction: interaction,
                        serverKey: activeServerKey,
                        spaceId: widget.spaceId,
                      ),
                    if (!widget.grouped)
                      MessageAuthorHeader(
                        name: _authorName,
                        nameColor: widget.nameColor,
                        // A long name must ellipsize rather than push the
                        // timestamp out of a narrow row.
                        ellipsizeName: true,
                        onNameTap: tappable ? openPopout : null,
                        onNameLongPressStart: userMenuEnabled
                            ? (d) => _openUserMenu(d.globalPosition)
                            : null,
                        onNameSecondaryTapUp: userMenuEnabled
                            ? (d) => _openUserMenu(d.globalPosition)
                            : null,
                        pinned: message.pinned,
                        origin: _authorOrigin,
                        time: _time,
                        timeTooltip: _fullTime,
                        edited: message.editedAt != null,
                        appBadge: accordMessageHasAppBadge(
                          message,
                          member: widget.author,
                          user: widget.authorUser,
                        ),
                      ),
                    if (_editing)
                      _buildEditor(theme, colors)
                    else if (isLoadingMessage(message))
                      MessageThinking(botName: _authorName)
                    else if (isSystemMessage(message) ||
                        message.content.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child:
                            isPinMessage(message) &&
                                message.replyTo != null &&
                                widget.onJumpToMessage != null
                            ? Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 6,
                                children: [
                                  MessageBody(
                                    message: message,
                                    authorName: _authorName,
                                    spaceId: widget.spaceId,
                                  ),
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () => widget.onJumpToMessage!(
                                        message.replyTo!,
                                      ),
                                      child: Text(
                                        'Jump',
                                        style: theme.textTheme.labelMedium!
                                            .copyWith(color: colors.primary),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : MessageBody(
                                message: message,
                                authorName: _authorName,
                                spaceId: widget.spaceId,
                              ),
                      ),
                    if (message.poll case final poll?)
                      PollView(
                        poll: poll,
                        onVote: (answerId, {required remove}) =>
                            _votePoll(message.id, answerId, remove: remove),
                      ),
                    for (final sticker in message.stickers)
                      MessageSticker(sticker: sticker),
                    for (final attachment in message.attachments)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _buildAttachment(attachment, cdnUrl, theme),
                      ),
                    for (final upload in pendingUploads)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: _PendingAttachmentTile(upload: upload),
                      ),
                    if (ref.watch(
                          settingsControllerProvider.select(
                            (s) => s.showEmbeds,
                          ),
                        ) &&
                        (message.flags & (1 << 2)) == 0)
                      for (final embed in message.embeds)
                        AccordEmbedBox(embed: embed, cdnUrl: cdnUrl),
                    if (message.components != null)
                      MessageComponentsView(
                        message: message,
                        serverKey: activeServerKey,
                      ),
                    if (ephemeral)
                      EphemeralFooter(
                        onDismiss: () => ref
                            .read(
                              accordMessagesControllerProvider(
                                ref.readActiveServerKey() ?? '',
                                widget.channelId,
                              ).notifier,
                            )
                            .removeMessage(message.id),
                      ),
                    if ((message.reactions ?? const []).isNotEmpty ||
                        message.superReactions.isNotEmpty)
                      _buildReactions(message, theme, colors, cdnUrl),
                    if (message.replyCount > 0)
                      _buildThreadChip(message, theme, colors),
                  ],
                ),
              ),
              if (showHoverActions && !widget.narrow)
                ValueListenableBuilder<bool>(
                  valueListenable: _hover,
                  builder: (_, hovered, _) => hoverActionsFor(hovered),
                ),
            ],
          ),
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => _hover.value = true,
      onExit: (_) => _hover.value = false,
      child: widget.narrow && showHoverActions
          ? ValueListenableBuilder<bool>(
              valueListenable: _hover,
              builder: (_, hovered, content) => _FloatingActionsOverlay(
                // In the voice chat panel an inline action bar would leave the
                // message a few dozen pixels of width, so the bar floats over
                // the row's top-right corner instead — and only while hovered,
                // so it never covers the text or swallows a click. `_menuOpen`
                // extends that past the hover: the actions menu's barrier ends
                // the hover, and unmounting the button mid-menu loses the
                // selection (see [_menuStateChanged]).
                actions: hovered || _menuOpen ? hoverActionsFor(hovered) : null,
                child: content!,
              ),
              child: rowContent,
            )
          : rowContent,
    );
  }

  void _onTextContextMenu(Offset position, VoidCallback? copySelection) {
    if (!mounted || widget.selecting || _editing) return;
    _showActionsMenu(_message, position, copySelection);
  }

  AccordMessagesController get _channelMessages => ref.read(
    accordMessagesControllerProvider(
      ref.readActiveServerKey() ?? '',
      widget.channelId,
    ).notifier,
  );

  Future<String?> _votePoll(
    String messageId,
    int answerId, {
    required bool remove,
  }) async {
    final client = _client;
    if (client == null) return 'Not connected.';
    return _channelMessages.votePoll(
      client,
      messageId,
      answerId,
      remove: remove,
    );
  }

  Future<void> _endPoll(String messageId) async {
    final client = _client;
    if (client == null) return;
    final error = await _channelMessages.endPoll(client, messageId);
    if (error != null && mounted) showInfoSnack(context, error);
  }

  void _openThread(AccordMessage message) => showAccordThread(
    context,
    channelId: widget.channelId,
    spaceId: widget.spaceId,
    root: message,
    canManageMessages: widget.canManageMessages,
    onUserTap: widget.onUserTap,
    onUserContextMenu: widget.onUserContextMenu,
  );

  /// Marks [message] and everything after it unread locally, on the server
  /// (`manual: true`), and across the user's other devices.
  void _markUnread(AccordMessage message) {
    final serverKey = ref.readActiveServerKey();
    if (serverKey == null) return;
    final loaded =
        ref.read(
          accordMessagesControllerProvider(serverKey, widget.channelId),
        ) ??
        const <AccordMessage>[];
    final position = readPositionBefore(loaded.map((m) => m.id), message.id);
    unawaited(
      ref
          .read(readStateControllerProvider(serverKey).notifier)
          .markUnreadFrom(
            ref.read(accordAuthProvider.notifier).clientForKey(serverKey),
            widget.channelId,
            position,
            spaceId: widget.spaceId,
            latestMessageId: loaded.isEmpty ? message.id : loaded.last.id,
          ),
    );
  }

  /// Copies a `daccord://navigate/…` link for [message] in [spaceId].
  void _copyMessageLink(String spaceId, AccordMessage message) {
    Clipboard.setData(
      ClipboardData(
        text: messageLink(
          spaceId: spaceId,
          channelId: widget.channelId,
          messageId: message.id,
        ),
      ),
    );
    showInfoSnack(context, 'Message link copied');
  }

  /// Forwards [message] to another permitted channel or direct message.
  void _forward(AccordMessage message) {
    final spaceId = widget.spaceId;
    final serverKey = ref.readActiveServerKey() ?? '';
    final channelName = spaceId == null
        ? null
        : ref
              .read(accordChannelsControllerProvider(serverKey, spaceId))
              ?.firstWhereOrNull((c) => c.id == widget.channelId)
              ?.name;
    showForwardMessageDialog(
      context,
      message: message,
      authorName: _authorName,
      sourceLabel: channelName != null && channelName.isNotEmpty
          ? '#$channelName'
          : spaceId == null
          ? 'a direct message'
          : 'a channel',
      spaceId: spaceId,
    );
  }

  /// Reports [message]. Available in DMs too, where [_MessageRow.spaceId] is
  /// null: the dialog then files an account-level report and offers to block
  /// the author, rather than the action disappearing (#290).
  void _report(AccordMessage message) {
    showReportDialog(
      context,
      spaceId: widget.spaceId,
      targetType: 'message',
      targetId: message.id,
      channelId: widget.channelId,
      reportedUserId: message.authorId.isEmpty ? null : message.authorId,
      reportedName: _authorName,
    );
  }

  /// The long-press (mobile) / right-click (desktop) message menu. Bulk-select
  /// lives here as one entry rather than being the long-press itself, so the
  /// per-message actions stay reachable on touch.
  ///
  /// [message] is captured when the menu opens: the entries' callbacks only run
  /// once the menu has closed (an await), by which point the row may already be
  /// bound to a different message.
  void _showActionsMenu(
    AccordMessage message, [
    Offset? position,
    VoidCallback? copySelection,
  ]) {
    if (_editing) return;
    final authorName = _authorName;
    final canDelete = widget.isOwn || widget.canManageMessages;
    final canReport = !widget.isOwn;
    final canForward = isMessageForwardable(
      message,
      isGuest: ref.readIsGuest(),
    );
    final entries = <AccordMenuEntry>[
      if (copySelection != null)
        AccordMenuEntry(
          label: 'Copy selection',
          icon: Icons.content_copy,
          onSelected: copySelection,
        ),
      AccordMenuEntry(
        label: 'Add reaction',
        icon: Icons.add_reaction_outlined,
        onSelected: () => _openReactionPicker(message.id),
      ),
      AccordMenuEntry(
        label: 'Super reaction',
        icon: Icons.auto_awesome,
        onSelected: () => _openReactionPicker(message.id, superReaction: true),
      ),
      AccordMenuEntry(
        label: 'Reply',
        icon: Icons.reply,
        onSelected: widget.onReply,
      ),
      AccordMenuEntry(
        label: 'Thread',
        icon: Icons.forum_outlined,
        onSelected: () => _openThread(message),
      ),
      if (message.poll case final poll?
          when !poll.isClosedAt(DateTime.now()) &&
              (widget.isOwn || widget.canManageMessages))
        AccordMenuEntry(
          label: 'End poll',
          icon: Icons.stop_circle_outlined,
          onSelected: () => _endPoll(message.id),
        ),
      if (canForward)
        AccordMenuEntry(
          label: 'Forward',
          icon: Icons.shortcut,
          onSelected: () => _forward(message),
        ),
      if (widget.spaceId case final spaceId? when message.id.isNotEmpty)
        AccordMenuEntry(
          label: 'Copy message link',
          icon: Icons.link,
          onSelected: () => _copyMessageLink(spaceId, message),
        ),
      ...buildMessageActionEntries(
        content: accordMessageText(message, authorName: authorName),
        canEdit: widget.isOwn && !isSystemMessage(message),
        canDelete: canDelete,
        onEdit: () => _startEdit(message),
        onDelete: () => _delete(message, authorName: authorName),
        // Pin sits between Edit and Delete in this menu; it's site-specific
        // (the thread view has no pinning) so it slots in via [beforeDelete].
        beforeDelete: [
          if ((widget.canManageMessages || ref.readIsAdmin()) &&
              message.attachments.isNotEmpty &&
              (message.spaceId != null || ref.readIsAdmin()))
            AccordMenuEntry(
              label: 'Block files and delete',
              icon: Icons.block,
              onSelected: () => _blockFiles(message),
            ),
          if (widget.canManageMessages)
            AccordMenuEntry(
              label: message.pinned ? 'Unpin' : 'Pin',
              icon: message.pinned ? Icons.push_pin_outlined : Icons.push_pin,
              onSelected: () => _togglePin(message.id, pinned: message.pinned),
            ),
        ],
      ),
      AccordMenuEntry(
        label: 'Mark unread',
        icon: Icons.mark_chat_unread_outlined,
        onSelected: () => _markUnread(message),
      ),
      if (canReport)
        AccordMenuEntry(
          label: 'Report',
          icon: Icons.flag_outlined,
          onSelected: () => _report(message),
        ),
      if (widget.onLongPressSelect != null) ...[
        const AccordMenuEntry.divider(),
        AccordMenuEntry(
          label: 'Select messages',
          icon: Icons.checklist,
          onSelected: widget.onLongPressSelect,
        ),
      ],
    ];

    showAccordContextMenu(
      context,
      entries: entries,
      globalPosition: position,
      title: _authorName,
    );
  }

  Widget _buildThreadChip(
    AccordMessage message,
    ThemeData theme,
    BonfireThemeExtension colors,
  ) {
    final count = message.replyCount;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _openThread(message),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.forum_outlined, size: 14, color: colors.primary),
              const SizedBox(width: 6),
              Text(
                '$count ${count == 1 ? 'reply' : 'replies'}',
                style: theme.textTheme.labelMedium!.copyWith(
                  color: colors.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReactions(
    AccordMessage message,
    ThemeData theme,
    BonfireThemeExtension colors,
    String? cdnUrl,
  ) {
    final messageId = message.id;
    final spaceId = widget.spaceId;
    final customEmoji = spaceId == null
        ? const <AccordEmoji>[]
        : ref.watch(
                accordEmojisControllerProvider(
                  ref.readActiveServerKey() ?? '',
                  spaceId,
                ),
              ) ??
              const <AccordEmoji>[];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final sup in message.superReactions)
            _SuperReactionPill(
              key: ValueKey('super-${sup.emoji}'),
              superReaction: sup,
              child: (reaction) => _ReactionPill(
                reaction: reaction,
                superReaction: true,
                imageUrl: _reactionEmojiUrl(reaction, customEmoji, cdnUrl),
                trustedMediaBaseUrl: cdnUrl,
                onTap: () => _toggleSuperReaction(messageId, sup.emoji),
              ),
            ),
          for (final reaction in message.reactions ?? const <AccordReaction>[])
            _ReactionPill(
              reaction: reaction,
              imageUrl: _reactionEmojiUrl(reaction, customEmoji, cdnUrl),
              trustedMediaBaseUrl: cdnUrl,
              onTap: () => _toggleReaction(
                messageId,
                reaction.emoji['name']?.toString() ?? '',
                emojiId: reaction.emoji['id']?.toString(),
              ),
              onShowReactors: () => _showReactors(messageId, reaction),
            ),
        ],
      ),
    );
  }

  /// Resolves a custom reaction's image URL. Reactions only carry `{id, name}`,
  /// so the emoji is looked up from the space's catalog by id and resolved via
  /// the shared, federation-aware [accordEmojiUrl] (remote emoji resolve
  /// against their home CDN, as in message markup). A *qualified* id missing
  /// from the catalog resolves to nothing rather than the local CDN, because
  /// stripping its domain would request an unrelated local emoji with the same
  /// local id. Null for unicode reactions.
  String? _reactionEmojiUrl(
    AccordReaction reaction,
    List<AccordEmoji> customEmoji,
    String? cdnUrl,
  ) {
    final rawId = reaction.emoji['id']?.toString();
    final id =
        rawId ?? parseEmojiToken(reaction.emoji['name']?.toString() ?? '').id;
    if (id == null) return null;
    final match = customEmoji.firstWhereOrNull((e) => e.id == id);
    if (match == null && isRemoteId(id)) return null;
    return accordEmojiUrl(match ?? AccordEmoji(id: id), cdnUrl);
  }

  /// A compact "↩ Name preview" line above a reply message, resolving the
  /// referenced message from the loaded channel cache when available.
  Widget _buildReplyPreview(
    AccordMessage message,
    BonfireThemeExtension colors,
  ) {
    final theme = Theme.of(context);
    final referenced = widget.messagesById[message.replyTo];
    String name = 'Unknown';
    String preview = '';
    if (referenced != null) {
      // Same resolution order as the row header: member nickname → on-demand
      // user cache → "Unknown" while the fetch lands. Never the raw snowflake.
      final authorId = referenced.authorId;
      final member = widget.spaceId == null
          ? null
          : ref.watch(
              accordMembersControllerProvider(
                ref.readActiveServerKey() ?? '',
                widget.spaceId!,
              ).select((m) => m?[authorId]),
            );
      final user = ref.watch(
        accordUsersControllerProvider(
          ref.readActiveServerKey() ?? '',
        ).select((u) => u[authorId]),
      );
      name = accordMessageAuthorName(
        referenced,
        member: member,
        user: user,
        ensure: ref
            .read(
              accordUsersControllerProvider(
                ref.readActiveServerKey() ?? '',
              ).notifier,
            )
            .ensure,
      );
      final content = plainMessagePreview(
        accordMessageText(referenced, authorName: name),
      );
      preview = content.isEmpty
          ? (referenced.stickers.isNotEmpty
                ? referenced.stickers.map((s) => s.name).join(', ')
                : referenced.poll != null
                ? 'Poll: ${referenced.poll!.question}'
                : '(attachment)')
          : content;
    }
    final previewRow = Padding(
      padding: const EdgeInsets.only(bottom: 2, left: 2),
      child: Row(
        children: [
          Icon(Icons.reply, size: 12, color: colors.gray),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              preview.isEmpty ? name : '$name  $preview',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium!.copyWith(color: colors.gray),
            ),
          ),
        ],
      ),
    );
    if (widget.onJumpToMessage != null && message.replyTo != null) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onJumpToMessage!(message.replyTo!),
          child: previewRow,
        ),
      );
    }
    return previewRow;
  }

  /// Renders one attachment inline: tappable image (→ lightbox), video player,
  /// audio player, or a filename chip for other types.
  Widget _buildAttachment(
    AccordAttachment attachment,
    String? cdnUrl,
    ThemeData theme,
  ) {
    if (attachment.encryption != null) {
      final client = ref.accordClient;
      if (client != null && client.encryption != null) {
        return EncryptedAttachment(attachment: attachment, client: client);
      }
      return const Text('Encrypted attachment unavailable.');
    }
    final url = _attachmentUrl(attachment, cdnUrl);
    switch (_previewOf(attachment)) {
      case AttachmentPreview.image:
        return MessageMediaGate(
          source: attachment.url,
          trustedBaseUrl: cdnUrl,
          builder: (_, safeUrl) => MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => showImageLightbox(
                context,
                safeUrl,
                attachmentId: attachmentKey(attachment),
              ),
              child: _ImageAttachment(
                url: safeUrl,
                width: _asDouble(attachment.width),
                height: _asDouble(attachment.height),
              ),
            ),
          ),
        );
      case AttachmentPreview.video:
        return InlineVideoPlayer(
          url: url,
          filename: attachment.filename,
          width: _asDouble(attachment.width),
          height: _asDouble(attachment.height),
        );
      case AttachmentPreview.audio:
        return InlineAudioPlayer(url: url, filename: attachment.filename);
      case AttachmentPreview.none:
        return Text(
          '📎 ${attachment.filename}',
          style: theme.textTheme.bodyMedium,
        );
    }
  }

  Widget _buildEditor(ThemeData theme, BonfireThemeExtension colors) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _editController,
            focusNode: _editFocus,
            autofocus: true,
            enabled: !_busy,
            minLines: 1,
            maxLines: 6,
            style: theme.textTheme.bodyLarge,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: colors.darkGray,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
            onSubmitted: (_) => _saveEdit(),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              TextButton(
                onPressed: _busy ? null : _cancelEdit,
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: _busy ? null : _saveEdit,
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Whether [platform] is a desktop pointer platform where Shift+Click skips
/// the delete confirmation dialog and the Shift shortcut tip is relevant.
bool isDesktopDeletePlatform(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.linux ||
    platform == TargetPlatform.windows;

/// Shows a delete confirmation dialog with a preview of [message].
///
/// Desktop pointer platforms display a Shift+Click skip hint; mobile touch
/// platforms show an unambiguous permanent-deletion notice without desktop
/// keyboard jargon, inside a scrollable body so compact screens never overflow.
Future<bool?> showDeleteMessageDialog(
  BuildContext context, {
  required AccordMessage message,
  required String authorName,
  required String timestamp,
}) {
  final colors = BonfireThemeExtension.of(context);
  final preview = plainMessagePreview(
    accordMessageText(message, authorName: authorName),
  );
  final fallbackPreview = message.attachments.isNotEmpty
      ? (message.attachments.length == 1
            ? '(attachment)'
            : '(${message.attachments.length} attachments)')
      : '(no text)';
  final desktop = isDesktopDeletePlatform(Theme.of(context).platform);

  return showDialog<bool>(
    context: context,
    builder: (ctx) {
      final textTheme = Theme.of(ctx).textTheme;
      return AlertDialog(
        title: const Text('Delete Message'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Are you sure you want to delete this message?'),
                const SizedBox(height: 12),
                Container(
                  key: const Key('delete-message-preview'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: colors.gray.withValues(alpha: 0.24),
                    ),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 6),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              authorName,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall,
                            ),
                          ),
                          if (timestamp.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                timestamp,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall!.copyWith(
                                  color: colors.gray,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        preview.isEmpty ? fallbackPreview : preview,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  desktop
                      ? 'Tip: hold Shift while clicking Delete to skip this '
                            'confirmation.'
                      : 'This message will be permanently deleted.',
                  style: textTheme.labelSmall!.copyWith(color: colors.gray),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
}
