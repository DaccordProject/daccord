part of 'message_pane.dart';

/// Linux: the channel the composer uses as an ordering barrier with the GTK
/// embedder before a plain-Enter send.
///
/// Nothing on the platform side handles it, so `fl_engine.cc` answers it with
/// an empty reply straight away, on the platform thread, in order with the key
/// responses it already has queued. By the time that reply reaches Dart,
/// every text-input update GTK produced for keys typed before the Enter has
/// been delivered. See [_ComposerState._sendAfterNativeEdits].
@visibleForTesting
const composerNativeInputBarrierChannel = 'daccord/composer/input_barrier';

class _Composer extends ConsumerStatefulWidget {
  const _Composer({
    required this.channelId,
    this.channelName,
    this.hint,
    this.spaceId,
    required this.canMentionEveryone,
    this.slowmodeSeconds = 0,
    this.replyingTo,
    this.replyName,
    this.onCancelReply,
    this.onEditLastMessage,
  });

  final String channelId;
  final String? channelName;

  /// Placeholder override for panes whose channel has no name, such as a DM
  /// ("Message @name"). Defaults to "Message #channel".
  final String? hint;
  final String? spaceId;
  final bool canMentionEveryone;

  /// ↑ in an empty composer: opens the inline editor on the current user's
  /// most recent message in this channel (null when there is none).
  final VoidCallback? onEditLastMessage;

  /// The channel's slowmode in seconds, or 0 when it's off or the current
  /// user is exempt (see `effectiveSlowmodeSeconds`). Starts a local cooldown
  /// after each accepted send and picks the wording of a 429 countdown.
  final int slowmodeSeconds;
  final AccordMessage? replyingTo;
  final String? replyName;
  final VoidCallback? onCancelReply;

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer>
    with _ComposerEmojiSuggest {
  @override
  final _controller = TextEditingController();
  @override
  final _focusNode = FocusNode();
  final _emojiButtonKey = GlobalKey();
  bool _sending = false;

  /// Files the user has attached but not yet sent.
  final List<PendingAttachment> _attachments = [];

  /// True while a voice message is being recorded: the recorder replaces the
  /// text field and its buttons.
  bool _recordingVoice = false;

  /// True while a file drag is hovering the composer, which swaps the hint for
  /// a drop prompt and outlines the box.
  bool _dragging = false;

  /// Why the last attach or send didn't work, shown above the composer.
  /// Cleared when the user attaches again or retries the send.
  String? _error;

  /// The send cooldown in force — slowmode after an accepted send, or the
  /// `retry_after` of a server 429 — and the once-a-second tick that redraws
  /// its countdown. Nothing resends when it lapses: the user retries. Dropped
  /// on channel or account change, since it belongs to this channel alone.
  SendCooldown? _cooldown;
  Timer? _cooldownTicker;

  /// The server's typing indicator lasts ~10s, so we re-trigger at most once
  /// every 8s while the user keeps typing rather than on every keystroke.
  DateTime? _lastTypingSent;
  static const _typingInterval = Duration(seconds: 8);
  static final _broadcastMention = RegExp(r'@(everyone|here)\b');

  /// The `@` mention being typed, or null when the popup is hidden. A picked
  /// handle replaces its `[start, end)` range of `_controller.text`.
  ({int start, int end, String query})? _mention;

  /// The mention popup row ↑/↓ have moved to; back to the top on every new
  /// query.
  int _mentionIndex = 0;

  /// The `/name` being typed, or null when the command popup is hidden.
  String? _slashQuery;

  /// The command popup row ↑/↓ have moved to; back to the top on every new
  /// query.
  int _slashIndex = 0;

  /// The slash command picked from the popup, whose options are being filled
  /// in; null in plain message mode.
  AccordCommand? _command;

  /// Captured once so `dispose()` can persist the draft without touching `ref`,
  /// which Riverpod tears down before `dispose()` runs. Safe because
  /// `SettingsController` is `keepAlive`, so this notifier outlives the widget.
  late final SettingsController _settings;
  @override
  late String _serverKey;

  /// Text pastes longer than this prompt to send as a `.txt` attachment.
  static const _largePasteThreshold = 2000;

  @override
  void initState() {
    super.initState();
    _settings = ref.read(settingsControllerProvider.notifier);
    _serverKey = ref.readActiveServerKey() ?? '';
    _controller.text = ref
        .read(settingsControllerProvider)
        .draftFor(_serverKey, widget.channelId);
    // Intercept Ctrl/Cmd+V to support pasting images and large text (the
    // EditableText's own paste only handles inline text), and Shift+Enter to
    // insert a newline instead of sending.
    _focusNode.onKeyEvent = _onComposerKey;
  }

  KeyEventResult _onComposerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final mods = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final plain =
        !mods.isShiftPressed &&
        !mods.isControlPressed &&
        !mods.isMetaPressed &&
        !mods.isAltPressed;
    // While the mention popup has candidates it owns ↑/↓, Tab, Enter and
    // Escape; Enter used to send the half-typed `@idr` instead.
    if (_mention != null && widget.spaceId != null) {
      final result = _onMentionKey(event, mods);
      if (result != null) return result;
    }
    if (_emojiSuggest != null) {
      final result = _onEmojiSuggestKey(event, mods);
      if (result != null) return result;
    }
    // Ctrl+E / Cmd+E opens the emoji picker.
    if (event is KeyDownEvent &&
        key == LogicalKeyboardKey.keyE &&
        (mods.isControlPressed || mods.isMetaPressed) &&
        !mods.isShiftPressed &&
        !mods.isAltPressed) {
      if (!_sending) _pickEmoji();
      return KeyEventResult.handled;
    }
    if (_slashQuery != null && _command == null && widget.spaceId != null) {
      final result = _onSlashKey(event, mods);
      if (result != null) return result;
    }
    if (event is KeyDownEvent && key == LogicalKeyboardKey.escape) {
      if (widget.replyingTo != null && widget.onCancelReply != null) {
        widget.onCancelReply!();
        return KeyEventResult.handled;
      }
    }
    // ↑ in an empty composer edits the last message you sent.
    if (event is KeyDownEvent &&
        key == LogicalKeyboardKey.arrowUp &&
        plain &&
        _controller.text.isEmpty &&
        widget.onEditLastMessage != null) {
      widget.onEditLastMessage!();
      return KeyEventResult.handled;
    }
    if (kIsWeb) {
      // Browsers deliver clipboard contents through the focused HTML editor's
      // paste/input event. Consuming Ctrl/Cmd+V cancels that event, and the
      // async Clipboard API may be unavailable or require a separate
      // permission, so paste stays with the browser. Shift+Enter is still
      // claimed: the HTML editor behind a `send` field submits on it exactly
      // like the desktop embedders do, and it sent the message instead of
      // breaking the line.
      if (isShiftEnterChord(event, mods) && !_isComposing) {
        _insertAtCursor('\n');
        _onChanged(_controller.text);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (composerUsesNativeNewlines) {
      if (_awaitingNativeEdits) {
        // A plain-Enter send is waiting for GTK's earlier edits. Keys must not
        // reach GTK now, or their updates would be computed on the draft that
        // is about to be cleared. Keep their text and replay it after.
        final text = bufferedKeyText(event, mods);
        if (text != null) _typedWhileAwaiting.write(text);
        return KeyEventResult.handled;
      }
      if (isPlainEnter(event, mods) && !_isComposing) {
        // Held Enter repeats are swallowed: they must neither resend nor
        // fall through to the embedder as newlines.
        if (event is KeyDownEvent) _sendAfterNativeEdits();
        return KeyEventResult.handled;
      }
      // Shift+Enter (and Enter with any other modifier, or during a
      // composition) goes to GTK's input method and then the embedder, which
      // inserts the newline itself. See [composerUsesNativeNewlines].
    } else if (isShiftEnterChord(event, mods) && !_isComposing) {
      _insertAtCursor('\n');
      _onChanged(_controller.text);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final isPaste =
        (mods.isControlPressed || mods.isMetaPressed) &&
        event.logicalKey == LogicalKeyboardKey.keyV;
    if (!isPaste) return KeyEventResult.ignored;
    // Consume and handle the paste ourselves (image / large-text aware).
    _handlePaste();
    return KeyEventResult.handled;
  }

  /// Keyboard for the mention popup: ↑/↓ move the highlight, Tab or Enter
  /// insert the highlighted handle, Escape closes it. Null when the key isn't
  /// the popup's or it has no candidates, so Enter still sends.
  KeyEventResult? _onMentionKey(KeyEvent event, HardwareKeyboard mods) {
    final key = event.logicalKey;
    final isEnter = isPlainEnter(event, mods);
    final isTab = key == LogicalKeyboardKey.tab;
    final isUp = key == LogicalKeyboardKey.arrowUp;
    final isDown = key == LogicalKeyboardKey.arrowDown;
    final isEscape = key == LogicalKeyboardKey.escape;
    if (!(isEnter || isTab || isUp || isDown || isEscape)) return null;
    if (isEscape) {
      if (event is KeyDownEvent) setState(() => _mention = null);
      return KeyEventResult.handled;
    }
    final entries = _mentionEntries();
    if (entries.isEmpty) return null;
    final index = _mentionIndex.clamp(0, entries.length - 1);
    if (isUp || isDown) {
      // Dart's % is never negative for a positive divisor, so ↑ on the first
      // row wraps to the last.
      setState(
        () => _mentionIndex = (index + (isDown ? 1 : -1)) % entries.length,
      );
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) _pickMention(entries[index].handle);
    return KeyEventResult.handled;
  }

  /// Keyboard for the slash command popup: ↑/↓ move the highlight, Tab picks
  /// the highlighted command, Escape closes it. Enter picks when moved off the
  /// first row; on the first row it falls through to `_send` -> `_sendAsCommand`
  /// so `/skip` runs straight away and Linux keeps its native-input barrier.
  KeyEventResult? _onSlashKey(KeyEvent event, HardwareKeyboard mods) {
    final key = event.logicalKey;
    final isEnter = isPlainEnter(event, mods);
    final isTab = key == LogicalKeyboardKey.tab;
    final isUp = key == LogicalKeyboardKey.arrowUp;
    final isDown = key == LogicalKeyboardKey.arrowDown;
    final isEscape = key == LogicalKeyboardKey.escape;
    if (!(isEnter || isTab || isUp || isDown || isEscape)) return null;
    if (isEscape) {
      if (event is KeyDownEvent) setState(() => _slashQuery = null);
      return KeyEventResult.handled;
    }
    final spaceId = widget.spaceId;
    final query = _slashQuery;
    if (spaceId == null || query == null) return null;
    final commands =
        ref.read(spaceCommandsControllerProvider(_serverKey, spaceId)) ??
        const <AccordCommand>[];
    final matches = matchCommands(commands, query);
    if (matches.isEmpty) return null;
    final index = _slashIndex.clamp(0, matches.length - 1);
    if (isUp || isDown) {
      setState(
        () => _slashIndex = (index + (isDown ? 1 : -1)) % matches.length,
      );
      return KeyEventResult.handled;
    }
    if (isTab || (isEnter && index > 0)) {
      if (event is KeyDownEvent) _pickCommand(matches[index]);
      return KeyEventResult.handled;
    }
    return null;
  }

  /// The popup's current candidates, in the order it shows them.
  List<_MentionEntry> _mentionEntries() {
    final spaceId = widget.spaceId;
    final mention = _mention;
    if (spaceId == null || mention == null) return const [];
    final members = ref.read(
      accordMembersControllerProvider(_serverKey, spaceId),
    );
    final space = ref
        .read(spacesControllerProvider)
        ?.firstWhereOrNull((s) => s.id == spaceId);
    return _mentionCandidates(
      members,
      space?.roles ?? const <AccordRole>[],
      mention.query,
      allowBroadcast: widget.canMentionEveryone,
    );
  }

  /// Whether the IME has reported a composition. Enter is left to the IME
  /// then, because it commits the candidate.
  bool get _isComposing {
    final composing = _controller.value.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  void _onSubmitted() {
    // EditableText unfocuses on a `send` action just before onSubmitted runs;
    // the field is enabled, so asking for focus straight back lands in the
    // same frame. (Not reached on Linux: see [composerUsesNativeNewlines].)
    _focusNode.requestFocus();
    _send();
  }

  /// Linux: a plain-Enter send is waiting for [_sendAfterNativeEdits]'s
  /// barrier.
  bool _awaitingNativeEdits = false;

  /// Text typed while [_awaitingNativeEdits], replayed after the send.
  final StringBuffer _typedWhileAwaiting = StringBuffer();

  /// Linux plain Enter: sends only once GTK has delivered every edit for keys
  /// typed before the Enter.
  ///
  /// Key events reach Dart before GTK's text update for them, so with
  /// `x Return` typed fast the Enter arrives while the `x` update is still
  /// queued, and reading the draft straight away would leave `x` behind.
  /// A round trip on [composerNativeInputBarrierChannel] is answered only
  /// after those queued updates, so the draft is complete when it returns.
  ///
  /// Keys pressed in that window (about a millisecond) are claimed and
  /// buffered by the key handler. If they reached GTK, it would apply them to
  /// the draft being sent, and the late update would bring that draft back
  /// after the clear. [_send] then reads and clears the draft synchronously,
  /// and the buffered text is inserted into the cleared field. That field edit
  /// reaches GTK before any later key does. The text-input connection is never
  /// restarted.
  Future<void> _sendAfterNativeEdits() async {
    _awaitingNativeEdits = true;
    try {
      await const BasicMessageChannel<Object?>(
        composerNativeInputBarrierChannel,
        StandardMessageCodec(),
      ).send(null).timeout(const Duration(milliseconds: 250));
    } catch (_) {
      // No reply only costs the ordering guarantee; don't leave Enter dead.
    }
    if (!mounted) return;
    _awaitingNativeEdits = false;
    final typed = _typedWhileAwaiting.toString();
    _typedWhileAwaiting.clear();
    _send();
    if (typed.isNotEmpty) {
      _insertAtCursor(typed);
      _onChanged(_controller.text);
    }
  }

  /// Handles a clipboard paste: an image becomes a pending attachment; very
  /// large text prompts to attach it as a `.txt` file; otherwise the text is
  /// inserted inline. Ports the reference composer's paste handling.
  Future<void> _handlePaste() async {
    Uint8List? image;
    try {
      image = await Pasteboard.image;
    } catch (_) {}
    if (!mounted) return;
    if (image != null && image.isNotEmpty) {
      // The clipboard image isn't necessarily a PNG; sniff the bytes so the
      // name matches the content.
      _addFiles([
        PendingAttachment.fromBytes(
          name: pastedImageFilename(image),
          bytes: image,
        ),
      ]);
      return;
    }

    var text = '';
    try {
      text = await Pasteboard.text ?? '';
    } catch (_) {}
    if (!mounted || text.isEmpty) return;

    if (text.length > _largePasteThreshold) {
      final asFile = await _confirmLargePaste(text.length);
      if (!mounted || asFile == null) return;
      if (asFile) {
        final bytes = Uint8List.fromList(utf8.encode(text));
        _addFiles([
          PendingAttachment.fromBytes(name: 'message.txt', bytes: bytes),
        ]);
        return;
      }
    }
    _insertAtCursor(text);
  }

  /// Asks whether a large paste should become a `.txt` attachment. Returns true
  /// (file), false (inline), or null (cancelled).
  Future<bool?> _confirmLargePaste(int length) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste large text'),
        content: Text(
          "That's a lot of text ($length characters). Attach it as a .txt "
          'file instead of pasting inline?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Paste inline'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Attach as file'),
          ),
        ],
      ),
    );
  }

  @override
  void didUpdateWidget(_Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A reply started from a message's hover bar or menu lands the caret
    // here: typing straight after "Reply" went nowhere otherwise.
    final reply = widget.replyingTo;
    if (reply != null && reply.id != oldWidget.replyingTo?.id) {
      _focusNode.requestFocus();
    }
    final nextServerKey = ref.readActiveServerKey() ?? '';
    if (oldWidget.channelId != widget.channelId ||
        nextServerKey != _serverKey) {
      // Channel switched within the same composer instance: persist the
      // outgoing channel's draft and restore the incoming channel's.
      _saveDraft(oldWidget.channelId, _controller.text);
      _controller.text = ref
          .read(settingsControllerProvider)
          .draftFor(nextServerKey, widget.channelId);
      _serverKey = nextServerKey;
      _lastTypingSent = null;
      _mention = null;
      _mentionIndex = 0;
      _emojiSuggest = null;
      _emojiIndex = 0;
      _slashQuery = null;
      _slashIndex = 0;
      _command = null;
      // The cooldown was this channel's (or this account's); a rebuild is
      // already underway, so no setState.
      _cooldownTicker?.cancel();
      _cooldownTicker = null;
      _cooldown = null;
      // A recording in progress belonged to the old channel: dropping the
      // recorder from the tree discards it rather than sending it here.
      _recordingVoice = false;
    } else if (widget.slowmodeSeconds == 0 &&
        oldWidget.slowmodeSeconds > 0 &&
        _cooldown?.kind == SendCooldownKind.slowmode) {
      // Slowmode was switched off, or the user just became exempt.
      _cooldownTicker?.cancel();
      _cooldownTicker = null;
      _cooldown = null;
    }
  }

  /// Whether Send is withheld by the cooldown right now.
  bool get _sendBlocked => sendBlockedByCooldown(
    cooldown: _cooldown,
    now: DateTime.now(),
    hasAttachments: _attachments.isNotEmpty,
  );

  /// Installs [cooldown] (replacing any running one) and ticks the countdown
  /// once a second until it lapses. A null or already-expired cooldown clears.
  void _startCooldown(SendCooldown? cooldown) {
    _cooldownTicker?.cancel();
    _cooldownTicker = null;
    if (cooldown == null || !cooldown.isActive(DateTime.now())) {
      if (_cooldown != null) setState(() => _cooldown = null);
      return;
    }
    setState(() => _cooldown = cooldown);
    _cooldownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final current = _cooldown;
      if (current == null || !current.isActive(DateTime.now())) {
        _clearCooldown();
        return;
      }
      setState(() {});
    });
  }

  void _clearCooldown() {
    _cooldownTicker?.cancel();
    _cooldownTicker = null;
    if (_cooldown == null) return;
    setState(() => _cooldown = null);
  }

  /// Persists [text] as the draft for [channelId] (mirrors the reference
  /// client's `Config.set_draft_text`).
  void _saveDraft(String channelId, String text) {
    _settings.setDraft(_serverKey, channelId, text);
  }

  @override
  void dispose() {
    _cooldownTicker?.cancel();
    _saveDraft(widget.channelId, _controller.text);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _updateMentionState(value);
    _updateEmojiSuggestState(value);
    _updateSlashState(value);
    if (value.trim().isEmpty) return;
    final now = DateTime.now();
    if (_lastTypingSent != null &&
        now.difference(_lastTypingSent!) < _typingInterval) {
      return;
    }
    _lastTypingSent = now;
    ref.accordClient?.messages.typing(widget.channelId);
  }

  /// Shows, updates or hides the mention popup for the caret position. The
  /// popup itself is only built when there are candidates to show.
  void _updateMentionState(String text) {
    final mention = widget.spaceId == null
        ? null
        : findMentionTrigger(text, _controller.value.selection);
    if (mention == null && _mention == null) return;
    setState(() {
      if (mention?.query != _mention?.query) _mentionIndex = 0;
      _mention = mention;
    });
  }

  /// Shows, updates or hides the slash command popup.
  void _updateSlashState(String text) {
    final query = widget.spaceId == null ? null : slashQuery(text);
    if (query == _slashQuery) return;
    setState(() {
      _slashIndex = 0;
      _slashQuery = query;
    });
  }

  /// Switches the box to filling in [command]'s options.
  void _pickCommand(AccordCommand command) {
    _controller.clear();
    _saveDraft(widget.channelId, '');
    setState(() {
      _slashQuery = null;
      _slashIndex = 0;
      _mention = null;
      _command = command;
    });
  }

  void _cancelCommand() {
    setState(() => _command = null);
    _focusNode.requestFocus();
  }

  /// Runs [command] with [options]; resolves to the reason it failed, or
  /// null. The bot's answer arrives as a message; until it does, the box says
  /// the command is on its way.
  Future<String?> _runCommand(
    AccordCommand command,
    List<Map<String, dynamic>> options,
  ) async {
    final client = ref.accordClient;
    if (client == null) return 'Not connected.';
    final result = await client.interactions.runCommand(
      channelId: widget.channelId,
      commandId: command.id,
      options: options,
    );
    final data = result.data;
    final id = result.ok && data is Map ? data['id'] as String? : null;
    if (id == null) {
      return result.errorMessageOr('Could not run /${command.name}');
    }
    ref
        .read(interactionTrackerProvider.notifier)
        .started(
          PendingInteraction(
            id: id,
            channelId: widget.channelId,
            serverKey: _serverKey,
            commandName: command.name,
          ),
        );
    if (mounted && identical(_command, command)) {
      setState(() => _command = null);
      _focusNode.requestFocus();
    }
    return null;
  }

  /// `/name text` typed in full: runs the command when the text fills it,
  /// opens its form when it needs more, or picks the top match of a partial
  /// `/na`. Returns whether [text] was handled as a command. Decides
  /// synchronously, so the box is cleared in the same turn as a plain send
  /// (the Linux send barrier relies on it).
  bool _sendAsCommand(String text) {
    final spaceId = widget.spaceId;
    if (spaceId == null || !text.startsWith('/') || _attachments.isNotEmpty) {
      return false;
    }
    final commands =
        ref.read(spaceCommandsControllerProvider(_serverKey, spaceId)) ??
        const <AccordCommand>[];
    if (commands.isEmpty) return false;
    final quick = parseQuickCommand(text, commands);
    if (quick != null) {
      _controller.clear();
      _saveDraft(widget.channelId, '');
      setState(() {
        _slashQuery = null;
        _slashIndex = 0;
      });
      unawaited(
        _runCommand(quick.command, quick.options).then((error) {
          if (error == null || !mounted) return;
          if (_controller.text.isEmpty) _controller.text = text;
          setState(() => _error = error);
        }),
      );
      return true;
    }
    final typedName = RegExp(
      r'^/(\S+)',
    ).firstMatch(text)?.group(1)?.toLowerCase();
    final exact = commands
        .where((c) => c.name.toLowerCase() == typedName)
        .firstOrNull;
    final query = slashQuery(text);
    final pick =
        exact ??
        (query == null ? null : matchCommands(commands, query).firstOrNull);
    if (pick == null) return false;
    _pickCommand(pick);
    return true;
  }

  /// Replaces the active `@query` with `@handle ` and dismisses the popup.
  /// Mirrors the reference's `_on_mention_picked`.
  void _pickMention(String handle) {
    final mention = _mention;
    if (mention == null || mention.end > _controller.text.length) return;
    _controller.value = insertAtSelection(
      TextEditingValue(
        text: _controller.text,
        selection: TextSelection(
          baseOffset: mention.start,
          extentOffset: mention.end,
        ),
      ),
      '@$handle ',
    );
    setState(() => _mention = null);
    _focusNode.requestFocus();
  }

  /// Opens the system file picker.
  ///
  /// No `allowedExtensions` filter: the Accord server enforces no type
  /// allow-list on message attachments (only size and count — see
  /// `AccordServerLimits`), so filtering here would hide legitimate files.
  /// Unrecognised types attach and upload; they just don't preview inline.
  ///
  /// The picker can throw rather than return null (Windows' legacy
  /// `GetOpenFileNameW` fails on a cloud placeholder or an over-MAX_PATH
  /// selection); unguarded, that escapes the unawaited `onPressed` and the
  /// attach button appears to do nothing.
  Future<void> _pickFiles() async {
    final FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: true,
      );
    } catch (e) {
      debugPrint('File picker failed: $e');
      if (mounted) {
        setState(() => _error = "Couldn't open the file picker: $e");
      }
      return;
    }
    if (result == null || !mounted) return;
    _addFiles([for (final file in result.files) PendingAttachment(file)]);
  }

  Future<void> _onDrop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    if (_sending) return;
    final dropped = await readDroppedFiles(
      details.files,
      maxBytes: ref.read(serverLimitsControllerProvider).maxAttachmentBytes,
    );
    if (!mounted) return;
    _addFiles(dropped.accepted, alsoRejected: dropped.rejections);
  }

  /// Attaches every file in [files] that passes the connected server's
  /// limits, and reports the ones that don't, along with any [alsoRejected]
  /// lines the caller screened out itself. A file dropped in silence would
  /// look like the attach button doing nothing.
  void _addFiles(
    Iterable<PendingAttachment> files, {
    List<String> alsoRejected = const [],
  }) {
    final limits = ref.read(serverLimitsControllerProvider);
    final screened = screenAttachments(
      files,
      maxBytes: limits.maxAttachmentBytes,
      maxCount: limits.maxAttachmentsPerMessage,
      alreadyAttached: _attachments.length,
    );
    final rejections = [...alsoRejected, ...screened.rejections];
    setState(() {
      _attachments.addAll(screened.accepted);
      _error = rejections.isEmpty ? null : rejections.join('\n');
    });
  }

  void _startVoiceMessage() {
    setState(() {
      _recordingVoice = true;
      _error = null;
    });
  }

  /// A finished voice message is sent straight away, like any attachment.
  void _onVoiceMessageRecorded(PendingAttachment file) {
    if (!mounted) return;
    setState(() => _recordingVoice = false);
    _addFiles([file]);
    if (_attachments.contains(file)) unawaited(_send());
  }

  void _onVoiceMessageClosed(String? error) {
    if (!mounted) return;
    setState(() {
      _recordingVoice = false;
      _error = error;
    });
  }

  void _removeAttachment(PendingAttachment file) {
    setState(() => _attachments.remove(file));
  }

  void _createPoll() {
    final client = ref.accordClient;
    if (client == null) return;
    final controller = ref.read(
      accordMessagesControllerProvider(
        ref.readActiveServerKey() ?? '',
        widget.channelId,
      ).notifier,
    );
    showCreatePollDialog(
      context,
      create:
          ({
            required question,
            required answers,
            required allowMultiselect,
            required durationHours,
          }) => controller.createPoll(
            client,
            question: question,
            answers: answers,
            allowMultiselect: allowMultiselect,
            durationHours: durationHours,
          ),
    );
  }

  Future<void> _pickEmoji() async {
    Offset? anchor;
    final box =
        _emojiButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      anchor = box.localToGlobal(box.size.center(Offset.zero));
    }
    final pick = await showAccordEmojiPicker(
      context,
      spaceId: widget.spaceId,
      anchor: anchor,
    );
    if (pick == null || !mounted) return;
    _insertAtCursor(pick.composerText);
    _updateEmojiSuggestState(_controller.text);
  }

  Rect? _anchorRectOf(BuildContext buttonContext) {
    final box = buttonContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  /// Sends a sticker picked from the spaces the user belongs to.
  Future<void> _pickSticker(BuildContext buttonContext) async {
    final spaceId = widget.spaceId;
    if (spaceId == null || _sending || _sendBlocked) return;
    final sticker = await showStickerPicker(
      context,
      spaceId: spaceId,
      anchorRect: _anchorRectOf(buttonContext),
    );
    final client = ref.accordClient;
    if (sticker == null || client == null || !mounted) return;
    final replyTo = widget.replyingTo?.id;
    setState(() {
      _sending = true;
      _error = null;
    });
    RestResult? result;
    String? thrownError;
    try {
      result = await client.stickers.send(
        widget.channelId,
        sticker.id,
        replyTo: replyTo,
      );
    } catch (e) {
      debugPrint('Sticker send failed: $e');
      thrownError = 'Could not send the sticker: $e';
    }
    if (!mounted) return;
    final message = result?.data;
    if (result != null && result.ok && message is AccordMessage) {
      ref
          .read(
            accordMessagesControllerProvider(
              ref.readActiveServerKey() ?? '',
              widget.channelId,
            ).notifier,
          )
          .addMessage(message);
      setState(() => _sending = false);
      _startCooldown(
        cooldownAfterSend(
          slowmodeSeconds: widget.slowmodeSeconds,
          now: DateTime.now(),
        ),
      );
      soundManager.play('message_sent');
      widget.onCancelReply?.call();
      if (shouldUseDesktopLayout(context)) _focusNode.requestFocus();
      return;
    }
    final failure = result != null
        ? SendFailure.fromResult(result, 'Could not send the sticker')
        : SendFailure(thrownError ?? 'Could not send the sticker');
    final cooldown = cooldownFromFailure(
      failure: failure,
      slowmodeSeconds: widget.slowmodeSeconds,
      now: DateTime.now(),
    );
    setState(() {
      _sending = false;
      _error = cooldown == null ? failure.message : null;
    });
    if (cooldown != null) _startCooldown(cooldown);
  }

  void _insertAtCursor(String text) {
    _controller.value = insertAtSelection(_controller.value, text);
    _focusNode.requestFocus();
  }

  Future<void> _send() async {
    // Emoticons convert on send, not on render, so the stored content holds the
    // real glyph for every other client (and for edit/copy here).
    final raw = _controller.text;
    final text =
        ref.read(settingsControllerProvider.select((s) => s.convertEmoticons))
        ? applyEmoticons(raw)
        : raw;
    if ((text.trim().isEmpty && _attachments.isEmpty) || _sending) return;
    if (_sendAsCommand(raw)) return;
    // Enter/Send during a cooldown does nothing; the countdown says why.
    if (_sendBlocked) return;

    final client = ref.accordClient;
    if (client == null) return;

    final controller = ref.read(
      accordMessagesControllerProvider(
        ref.readActiveServerKey() ?? '',
        widget.channelId,
      ).notifier,
    );
    final replyTo = widget.replyingTo?.id;
    final attachments = List<PendingAttachment>.of(_attachments);
    // Content type resolved when the file was attached (magic bytes → platform
    // MIME → extension table), not re-guessed from the extension here.
    final files = [for (final file in attachments) file.toUploadPart()];
    // Empty the composer up front rather than after the round-trip. The field
    // is never disabled (that would drop focus and the mobile keyboard for the
    // whole send), so it has to be free for the next message straight away;
    // everything cleared here comes back if the send fails.
    _controller.clear();
    _saveDraft(widget.channelId, '');
    _lastTypingSent = null;
    setState(() {
      _sending = true;
      _error = null;
      _attachments.clear();
      _mention = null;
      _emojiSuggest = null;
    });

    SendFailure? error;
    try {
      error = await controller.sendWithAttachments(
        client,
        text,
        files,
        replyTo: replyTo,
      );
    } catch (e) {
      // Escaping this unawaited callback would leave the composer stuck
      // sending, with the user's text and attachments gone.
      debugPrint('Send failed: $e');
      error = SendFailure('Failed to send: $e');
    }
    if (!mounted) return;
    if (error == null) {
      setState(() => _sending = false);
      // Slowmode: the server will refuse another message for this long, so
      // don't offer one. Its 429 corrects this timer if the clocks disagree.
      _startCooldown(
        cooldownAfterSend(
          slowmodeSeconds: widget.slowmodeSeconds,
          now: DateTime.now(),
        ),
      );
      soundManager.play('message_sent');
      widget.onCancelReply?.call();
      return;
    }
    // Failed: hand the message back so it can be fixed and retried, keeping any
    // attachments ahead of ones added while this send was in flight. A rate
    // limit (slowmode or an upload budget) becomes a countdown rather than an
    // error to dismiss — the server's retry_after is the whole story, and the
    // message was sent exactly once, so there is nothing to retry until then.
    final cooldown = cooldownFromFailure(
      failure: error,
      hasAttachments: attachments.isNotEmpty,
      slowmodeSeconds: widget.slowmodeSeconds,
      now: DateTime.now(),
    );
    final errorText = cooldown == null ? error.message : null;
    setState(() {
      _sending = false;
      _error = errorText;
      _attachments.insertAll(0, attachments);
    });
    restoreFailedSend(_controller, text);
    _saveDraft(widget.channelId, _controller.text);
    if (cooldown != null) _startCooldown(cooldown);
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    // Avoid contending with LiveKit's active mic/audio session: disable
    // starting a voice recording mid-call, and discard one if a call connects.
    final inVoiceCall = ref.watch(
      voiceControllerProvider.select((v) => v.isConnected),
    );
    ref.listen(voiceControllerProvider.select((v) => v.isConnected), (
      _,
      connected,
    ) {
      if (connected && _recordingVoice) {
        setState(() => _recordingVoice = false);
      }
    });
    // Watched, not read: the limits arrive a round-trip after connect, and the
    // attach button's enabled state depends on the count limit.
    final limits = ref.watch(serverLimitsControllerProvider);
    final atAttachmentLimit =
        _attachments.length >= limits.maxAttachmentsPerMessage;
    final hint = _dragging
        ? 'Drop files to attach'
        : widget.hint ??
              (widget.channelName?.isNotEmpty == true
                  ? 'Message #${widget.channelName}'
                  : 'Message');
    final now = DateTime.now();
    final cooldown = _cooldown != null && _cooldown!.isActive(now)
        ? _cooldown
        : null;
    final sendBlocked = sendBlockedByCooldown(
      cooldown: cooldown,
      now: now,
      hasAttachments: _attachments.isNotEmpty,
    );
    // A voice message is an upload, so an upload budget holds it back too.
    final voiceBlocked = sendBlockedByCooldown(
      cooldown: cooldown,
      now: now,
      hasAttachments: true,
    );
    // Configured capacity, shown as guidance beside the per-message limits;
    // only the server knows what's left this minute.
    final budgetHint = uploadBudgetHint(
      requestsPerMinute: limits.uploadRequestsPerMinute,
      bytesPerMinute: limits.uploadBytesPerMinute,
    );
    final String? cooldownLine = cooldown != null
        ? [
            sendCooldownLabel(cooldown, now),
            if (cooldown.kind == SendCooldownKind.rateLimited &&
                budgetHint != null)
              budgetHint,
          ].join(' ')
        : widget.slowmodeSeconds > 0
        ? slowmodeHint(widget.slowmodeSeconds)
        : null;
    // A DropTarget keeps receiving drags even when covered, so it's disabled
    // while a dialog/sheet (emoji picker, lightbox, …) is on top of the pane.
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    return DropTarget(
      enable: !_sending && !_recordingVoice && onTop,
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _onDrop,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            // A shade lifted off the chat surface so the box reads as a field.
            color: Color.lerp(colors.background, colors.dirtyWhite, 0.05),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _dragging ? colors.primary : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.replyingTo != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 4, 0),
                  child: Row(
                    children: [
                      Icon(Icons.reply, size: 14, color: colors.gray),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Replying to ${widget.replyName ?? 'message'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.labelMedium!.copyWith(color: colors.gray),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cancel reply',
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onCancelReply,
                        icon: Icon(Icons.close, size: 14, color: colors.gray),
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 4, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: InlineError(_error!, centered: false)),
                      IconButton(
                        tooltip: 'Dismiss',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _error = null),
                        icon: Icon(Icons.close, size: 14, color: colors.gray),
                      ),
                    ],
                  ),
                ),
              if (_attachments.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final file in _attachments)
                        _AttachmentChip(
                          attachment: file,
                          onRemove: _sending
                              ? null
                              : () => _removeAttachment(file),
                        ),
                    ],
                  ),
                ),
              if (!widget.canMentionEveryone)
                // Follows the text itself: pastes and programmatic edits don't
                // otherwise rebuild the composer.
                ValueListenableBuilder(
                  valueListenable: _controller,
                  builder: (context, value, _) =>
                      _broadcastMention.hasMatch(value.text)
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              "You don't have permission to mention @everyone or @here in this channel.",
                              style: Theme.of(context).textTheme.bodySmall!
                                  .copyWith(color: colors.yellow),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              if (cooldownLine != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        size: 14,
                        color: cooldown != null ? colors.yellow : colors.gray,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          cooldownLine,
                          style: Theme.of(context).textTheme.bodySmall!
                              .copyWith(
                                color: cooldown != null
                                    ? colors.yellow
                                    : colors.gray,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_mention != null && widget.spaceId != null)
                _MentionPopup(
                  spaceId: widget.spaceId!,
                  query: _mention!.query,
                  allowBroadcast: widget.canMentionEveryone,
                  onPick: _pickMention,
                  highlighted: _mentionIndex,
                ),
              if (_emojiSuggest != null && _mention == null)
                _EmojiSuggestPopup(
                  entries: _emojiSuggestions(),
                  query: _emojiSuggest!.query,
                  cdnUrl: ref.readCdnUrl(),
                  onPick: _pickEmojiSuggestion,
                  highlighted: _emojiIndex,
                ),
              if (_slashQuery != null &&
                  _command == null &&
                  widget.spaceId != null)
                CommandPopup(
                  serverKey: _serverKey,
                  spaceId: widget.spaceId!,
                  query: _slashQuery!,
                  onPick: _pickCommand,
                  highlighted: _slashIndex,
                ),
              InteractionStatusLine(
                channelId: widget.channelId,
                serverKey: _serverKey,
              ),
              if (_command != null && widget.spaceId != null)
                CommandForm(
                  key: ValueKey('command-form-${_command!.id}'),
                  serverKey: _serverKey,
                  spaceId: widget.spaceId!,
                  command: _command!,
                  onRun: (options) => _runCommand(_command!, options),
                  onCancel: _cancelCommand,
                )
              else if (_recordingVoice)
                VoiceMessageRecorder(
                  onRecorded: _onVoiceMessageRecorded,
                  onClosed: _onVoiceMessageClosed,
                )
              else
                Row(
                  children: [
                    IconButton(
                      tooltip: atAttachmentLimit
                          ? 'Attachment limit reached '
                                '(${limits.maxAttachmentsPerMessage} per message)'
                          : [
                              'Attach files '
                                  '(${attachmentLimitsHint(maxBytes: limits.maxAttachmentBytes, maxCount: limits.maxAttachmentsPerMessage)})',
                              if (budgetHint != null) budgetHint,
                            ].join('\n'),
                      onPressed: _sending || atAttachmentLimit
                          ? null
                          : _pickFiles,
                      icon: Icon(
                        Icons.add_circle_outline,
                        size: 20,
                        color: atAttachmentLimit
                            ? colors.gray
                            : colors.dirtyWhite,
                      ),
                    ),
                    if (widget.spaceId != null)
                      IconButton(
                        key: const Key('poll-create'),
                        tooltip: 'Create a poll',
                        visualDensity: shouldUseDesktopLayout(context)
                            ? null
                            : VisualDensity.compact,
                        onPressed: _sending || sendBlocked ? null : _createPoll,
                        icon: Icon(
                          Icons.poll_outlined,
                          size: 20,
                          color: sendBlocked ? colors.gray : colors.dirtyWhite,
                        ),
                      ),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        // Deliberately never disabled while sending: a disabled
                        // TextField gives up focus (and the mobile keyboard) for
                        // the whole round-trip. The buttons below and the guard
                        // in _send() are what stop a double-send.
                        minLines: 1,
                        maxLines: 6,
                        textInputAction: composerUsesNativeNewlines
                            ? TextInputAction.newline
                            : TextInputAction.send,
                        onChanged: _onChanged,
                        onSubmitted: (_) => _onSubmitted(),
                        style: Theme.of(context).textTheme.bodyLarge,
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: hint,
                          hintStyle: Theme.of(
                            context,
                          ).textTheme.bodyLarge!.copyWith(color: colors.gray),
                        ),
                      ),
                    ),
                    IconButton(
                      key: _emojiButtonKey,
                      tooltip: 'Emoji',
                      onPressed: _sending ? null : _pickEmoji,
                      icon: Icon(
                        Icons.emoji_emotions_outlined,
                        size: 20,
                        color: colors.dirtyWhite,
                      ),
                    ),
                    if (widget.spaceId != null)
                      Consumer(
                        builder: (buttonContext, ref, _) {
                          if (!watchHasAvailableStickers(ref)) {
                            return const SizedBox.shrink();
                          }
                          return IconButton(
                            key: const Key('sticker-pick'),
                            tooltip: sendBlocked && cooldown != null
                                ? sendCooldownLabel(cooldown, now)
                                : 'Stickers',
                            onPressed: _sending || sendBlocked
                                ? null
                                : () => _pickSticker(buttonContext),
                            icon: Icon(
                              Icons.sticky_note_2_outlined,
                              size: 20,
                              color: sendBlocked
                                  ? colors.gray
                                  : colors.dirtyWhite,
                            ),
                          );
                        },
                      ),
                    ValueListenableBuilder(
                      valueListenable: _controller,
                      builder: (context, value, _) {
                        // Nothing typed or attached: the send slot records a
                        // voice message instead.
                        if (value.text.trim().isEmpty && _attachments.isEmpty) {
                          final voiceDisabled =
                              _sending || voiceBlocked || inVoiceCall;
                          final voiceTooltip = inVoiceCall
                              ? 'Leave the voice call to record a voice message'
                              : voiceBlocked && cooldown != null
                              ? sendCooldownLabel(cooldown, now)
                              : 'Record a voice message';
                          return IconButton(
                            key: const Key('voice-message-record'),
                            tooltip: voiceTooltip,
                            onPressed: voiceDisabled
                                ? null
                                : _startVoiceMessage,
                            icon: Icon(
                              Icons.mic_none,
                              size: 20,
                              color: voiceDisabled
                                  ? colors.gray
                                  : colors.dirtyWhite,
                            ),
                          );
                        }
                        return IconButton(
                          tooltip: sendBlocked && cooldown != null
                              ? sendCooldownLabel(cooldown, now)
                              : 'Send',
                          onPressed: _sending || sendBlocked ? null : _send,
                          icon: Icon(
                            Icons.send,
                            size: 20,
                            color: sendBlocked
                                ? colors.gray
                                : colors.dirtyWhite,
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
    );
  }
}
