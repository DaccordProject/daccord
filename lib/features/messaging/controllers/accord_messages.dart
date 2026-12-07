import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/controllers/reaction_journal.dart';
import 'package:bonfire/features/messaging/controllers/pending_uploads.dart';
import 'package:bonfire/features/messaging/controllers/history_request.dart';
import 'package:bonfire/features/messaging/utils/emoji_catalog.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/shared/controllers/load_failed.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/shared/utils/list_ext.dart';
import 'package:bonfire/features/messaging/utils/send_cooldown.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'accord_messages.g.dart';

/// An emoji whose aggregate must be settled from the reactor listing, with the
/// reaction changes the history fetch saw for it.
/// A reactor listing in flight: the snapshot generation it may settle, and
/// the reaction changes received since it started.
final class _ReactorRefresh {
  _ReactorRefresh(this.generation, this.ops);
  final int generation;
  final List<ReactionOp> ops;
}

typedef _PendingRefresh = ({
  String messageId,
  String key,
  Map<String, dynamic> emoji,
  List<ReactionOp> ops,
});

/// Channels that currently have a live message controller. The gateway handler
/// consults this so it only mutates caches the UI has actually opened, rather
/// than instantiating (and history-loading) a controller for every channel
/// that happens to receive a message.
typedef ServerChannelKey = ({String serverKey, String channelId});

final Set<ServerChannelKey> activeMessageChannels = <ServerChannelKey>{};

/// The channel the user is currently viewing, if any. The notification layer
/// consults this to avoid raising a notification for a message in the channel
/// that's already on screen. Set by the home screen as the selection changes.
ServerChannelKey? accordVisibleChannel;

bool isAccordChannelVisible(String serverKey, String channelId) {
  if (accordVisibleChannel != (serverKey: serverKey, channelId: channelId)) {
    return false;
  }
  final lifecycle = WidgetsBinding.instance.lifecycleState;
  return lifecycle == null || lifecycle == AppLifecycleState.resumed;
}

/// Whether this channel's history fetch failed, so the message pane can offer a
/// retry instead of spinning forever. The [LoadFailed] flag for this cache —
/// see there for the shared pattern.
LoadFailedProvider messagesLoadFailedProvider(
  String serverKey,
  String channelId,
) => loadFailedProvider('messages', serverKey, channelId);

/// A channel's recent message history, keyed by channel ID, ordered
/// oldest→newest for display. Self-loads via `messages.list` the first time
/// it's watched (once logged in) and is kept in sync by message
/// create/update/delete gateway events. `null` means "not loaded yet".
@Riverpod(keepAlive: false)
class AccordMessagesController extends _$AccordMessagesController {
  @override
  List<AccordMessage>? build(String serverKey, String channelId) {
    _history.reset();
    _resetReactorRefreshes();
    isLoadingOlder = false;
    hasMoreOlder = true;
    hasMoreNewer = false;
    _inFlightLoad = null;
    _inFlightOlder = null;
    ref.onDispose(_history.reset);
    ref.onDispose(_resetReactorRefreshes);
    ref.onDispose(() {
      _inFlightLoad = null;
      _inFlightOlder = null;
    });
    final key = (serverKey: serverKey, channelId: channelId);
    activeMessageChannels.add(key);
    ref.onDispose(() => activeMessageChannels.remove(key));

    final client = ref.watchAccordClientFor(serverKey);
    if (client != null) {
      _load(client, channelId);
    }
    return null;
  }

  /// How many messages to request per page. Used by both the initial load and
  /// the older-page cursor fetch; if a page comes back smaller than this we've
  /// reached the start of history.
  static const _pageSize = 50;

  /// True while [loadOlder] has an in-flight REST call. UI uses this to show a
  /// "loading older messages" indicator and to suppress duplicate fetches when
  /// the user keeps scrolling.
  bool isLoadingOlder = false;

  /// False once a page returned fewer than [_pageSize] messages — there's no
  /// older history to fetch. UI hides its "load older" affordance when set.
  bool hasMoreOlder = true;

  /// True when [state] holds a detached historical window loaded via `around`
  /// (jumping to a message far behind the live tail). Live gateway appends are
  /// suppressed while set so they don't create a timeline gap, and the pane
  /// offers a "Jump to present" action that calls [reload].
  bool hasMoreNewer = false;

  Future<void>? _inFlightLoad;
  Future<int>? _inFlightOlder;

  final _history = HistoryRequests();

  bool _owns(HistoryRequest request, AccordClient client) =>
      ref.mounted &&
      _history.owns(request) &&
      ref.isCurrentAccordClient(serverKey, client);

  Future<void> _load(AccordClient client, String channelId) {
    final future = _runLoad(client, channelId);
    _inFlightLoad = future;
    return future.whenComplete(() {
      if (identical(_inFlightLoad, future)) _inFlightLoad = null;
    });
  }

  Future<void> _runLoad(AccordClient client, String channelId) async {
    if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) return;
    final request = _history.begin();
    isLoadingOlder = false;
    try {
      final result = await client.messages.list(
        channelId,
        query: {'limit': _pageSize},
      );
      // build starts this synchronously: writes to other providers must follow
      // the await, and only the current request may publish any result.
      if (!_owns(request, client)) return;
      final list = result.listOrLog<AccordMessage>('messages for $channelId');
      if (list == null) {
        _setLoadFailed(true);
        return;
      }
      hasMoreOlder = list.length >= _pageSize;
      hasMoreNewer = false;
      final rows = _history.reconcile(list.reversed, state ?? const []);
      final pending = _replayReactions(rows);
      _snapshotGeneration++;
      state = rows;
      _setLoadFailed(false);
      _refreshReactors(client, pending);
    } catch (error) {
      // A throw (rather than a failed result) would otherwise leave the cache
      // null with no failure flag: a spinner that never resolves.
      debugPrint('Failed to load messages for $channelId: $error');
      if (_owns(request, client)) _setLoadFailed(true);
    } finally {
      if (_owns(request, client)) _history.finish(request);
    }
  }

  void _setLoadFailed(bool value) => ref
      .read(messagesLoadFailedProvider(serverKey, channelId).notifier)
      .set(value);

  /// Re-fetches the newest page, replacing the cache in place (no flash to the
  /// loading state). Used after a gateway re-identify: a fresh session gets no
  /// event replay, so anything that happened while disconnected is missing
  /// from the cache until refetched.
  Future<void> reload(AccordClient client) {
    // A reload supersedes an in-flight [loadOlder], whose cleanup will then no
    // longer run. Clear its spinner now, and notify: the older-history header
    // watches only this list, so a bare flag change (and a reload that then
    // fails without publishing a list) would leave the spinner up.
    if (isLoadingOlder) {
      isLoadingOlder = false;
      final s = state;
      if (s != null) state = [...s];
    }
    return _load(client, channelId);
  }

  /// Loads the previous page of messages (older than the currently-oldest one
  /// in cache) and prepends them to [state]. Idempotent under concurrent calls
  /// and a no-op once [hasMoreOlder] is false. Returns the number of new
  /// messages loaded (0 means "no more"). Mirrors the reference client's
  /// scroll-up pagination via the `before` cursor.
  Future<int> loadOlder(AccordClient client) {
    if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
      return Future.value(0);
    }
    if (_history.isLoading || !hasMoreOlder) return Future.value(0);
    final current = state;
    if (current == null || current.isEmpty) return Future.value(0);
    final future = _runLoadOlder(client, current);
    _inFlightOlder = future;
    return future.whenComplete(() {
      if (identical(_inFlightOlder, future)) _inFlightOlder = null;
    });
  }

  Future<int> _runLoadOlder(
    AccordClient client,
    List<AccordMessage> current,
  ) async {
    final request = _history.begin();
    isLoadingOlder = true;
    // Bump state so widgets watching the list rebuild and can show a spinner.
    state = [...current];
    try {
      final oldestId = current.first.id;
      final result = await client.messages.list(
        channelId,
        query: {'limit': _pageSize, 'before': oldestId},
      );
      if (!_owns(request, client)) return 0;
      final page = result.listOrLog<AccordMessage>(
        'older messages for $channelId',
      );
      if (page == null) return 0;
      if (page.length < _pageSize) hasMoreOlder = false;
      if (page.isEmpty) return 0;
      // REST returns newest-first within the page; prepend oldest-first.
      final older = _history.reconcile(page.reversed, const []);
      final newest = state ?? current;
      // Dedupe in case an overlapping message snuck in (e.g. live insert).
      final knownIds = newest.map((m) => m.id).toSet();
      final fresh = older.where((m) => knownIds.add(m.id)).toList();
      final pending = _replayReactions(fresh);
      state = [...fresh, ...newest];
      _refreshReactors(client, pending);
      return fresh.length;
    } finally {
      // Cleanup belongs to the request too: an obsolete page must not clear
      // a newer page's spinner or notify its listeners.
      if (_owns(request, client)) {
        _history.finish(request);
        isLoadingOlder = false;
        final s = state;
        if (s != null) state = [...s];
      }
    }
  }

  /// Ensures [messageId] is loaded in [state] so the pane can scroll to and
  /// highlight it.
  ///
  /// Waits for any in-flight initial load first, walks backwards contiguously
  /// up to [maxOlderPages] via [loadOlder] when attached to live history, and
  /// falls back to an `around` window when the target lies further back (or
  /// when already viewing a detached historical window). Returns true once
  /// [messageId] is present in [state], or false if it cannot be loaded into
  /// the channel timeline.
  Future<bool> ensureMessageLoaded(
    AccordClient client,
    String messageId, {
    int maxOlderPages = 6,
  }) async {
    if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
      return false;
    }

    if (state == null && _inFlightLoad != null) {
      await _inFlightLoad;
      if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
        return false;
      }
    }

    if (state == null) {
      await _load(client, channelId);
      if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
        return false;
      }
    }

    if (_containsMessage(messageId)) return true;

    if (_inFlightOlder != null) {
      await _inFlightOlder;
      if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
        return false;
      }
      if (_containsMessage(messageId)) return true;
    }

    if (!hasMoreNewer) {
      for (var page = 0; page < maxOlderPages && hasMoreOlder; page++) {
        final loaded = await loadOlder(client);
        if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
          return false;
        }
        if (_containsMessage(messageId)) return true;
        if (loaded <= 0) break;
      }
      if (!hasMoreOlder) return false;
    }

    return _loadAround(client, messageId);
  }

  bool _containsMessage(String messageId) =>
      state?.any((m) => m.id == messageId) ?? false;

  Future<bool> _loadAround(AccordClient client, String messageId) async {
    if (!ref.mounted || !ref.isCurrentAccordClient(serverKey, client)) {
      return false;
    }
    if (_history.isLoading) return false;
    final request = _history.begin();
    isLoadingOlder = true;
    final previous = state;
    if (previous != null) state = [...previous];
    try {
      final result = await client.messages.list(
        channelId,
        query: {'limit': _pageSize, 'around': messageId},
      );
      if (!_owns(request, client)) return false;
      final page = result.listOrLog<AccordMessage>(
        'messages around $messageId in $channelId',
      );
      if (page == null || page.isEmpty) return false;
      // REST returns newest-first within the page; display is oldest-first.
      final window = _history.reconcile(page.reversed, const []);
      if (!window.any((m) => m.id == messageId)) return false;

      final current = state ?? previous ?? const <AccordMessage>[];
      final overlapsCurrent =
          !hasMoreNewer &&
          window.any((m) => current.any((c) => c.id == m.id));
      if (overlapsCurrent) {
        final knownIds = current.map((m) => m.id).toSet();
        final older = window.where((m) => knownIds.add(m.id)).toList();
        final pending = _replayReactions(older);
        state = [...older, ...current];
        _refreshReactors(client, pending);
        return true;
      }

      hasMoreNewer = true;
      hasMoreOlder = true;
      final pending = _replayReactions(window);
      _snapshotGeneration++;
      state = window;
      _refreshReactors(client, pending);
      return true;
    } catch (error) {
      debugPrint('Failed to load messages around $messageId: $error');
      return false;
    } finally {
      if (_owns(request, client)) {
        _history.finish(request);
        isLoadingOlder = false;
        final s = state;
        if (s != null) state = [...s];
      }
    }
  }

  /// Sends [content] via `messages.create`. Returns null on success, or the
  /// server's own failure (message plus, for a 429, its `retry_after`) —
  /// used by the no-attachments path of [sendWithAttachments].
  ///
  /// One request per call: the SDK doesn't retry a rate-limited send, so a
  /// slowmode or upload-budget 429 comes straight back for the composer to
  /// turn into a countdown rather than a minutes-long busy Send.
  Future<SendFailure?> _createMessage(
    AccordClient client,
    String content, {
    String? replyTo,
  }) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return const SendFailure('Message is empty.');
    final data = <String, dynamic>{'content': trimmed};
    if (replyTo != null) data['reply_to'] = replyTo;
    final result = await client.messages.create(channelId, data);
    if (!ref.mounted) return const SendFailure('Message view closed.');
    if (!result.ok) {
      debugPrint('Failed to send message to $channelId: ${result.error}');
      return SendFailure.fromResult(result, 'Failed to send message.');
    }
    final message = result.data;
    if (message is AccordMessage) {
      if (hasMoreNewer) {
        unawaited(reload(client));
      } else {
        addMessage(message);
      }
    }
    return null;
  }

  /// Posts a poll to this channel. Returns null on success, or the reason it
  /// failed.
  Future<String?> createPoll(
    AccordClient client, {
    required String question,
    required List<String> answers,
    bool allowMultiselect = false,
    int durationHours = 24,
  }) async {
    final result = await client.polls.create(channelId, {
      'question': question.trim(),
      'answers': [
        for (final answer in answers) {'text': answer.trim()},
      ],
      'allow_multiselect': allowMultiselect,
      'duration_hours': durationHours,
    });
    if (!ref.mounted) return null;
    if (!result.ok) {
      return result.errorMessageOr('Failed to create the poll.');
    }
    final message = result.data;
    if (message is AccordMessage) addMessage(message);
    return null;
  }

  /// Votes for (or, with [remove], withdraws the vote for) [answerId] in the
  /// poll on [messageId]. Returns null on success, or the reason it failed.
  Future<String?> votePoll(
    AccordClient client,
    String messageId,
    int answerId, {
    bool remove = false,
  }) async {
    final result = remove
        ? await client.polls.unvote(channelId, messageId, answerId)
        : await client.polls.vote(channelId, messageId, answerId);
    if (!ref.mounted) return null;
    if (!result.ok) return result.errorMessageOr('Vote failed.');
    final message = result.data;
    if (message is AccordMessage) updateMessage(message);
    return null;
  }

  /// Ends the poll on [messageId] immediately. Returns null on success, or the
  /// reason it failed.
  Future<String?> endPoll(AccordClient client, String messageId) async {
    final result = await client.polls.expire(channelId, messageId);
    if (!ref.mounted) return null;
    if (!result.ok) return result.errorMessageOr('Could not end the poll.');
    final message = result.data;
    if (message is AccordMessage) updateMessage(message);
    return null;
  }

  /// Pins [messageId] in this channel, optimistically flipping its `pinned`
  /// flag (reverted on failure).
  ///
  /// Returns null on success, or the reason the pin failed — the caller must
  /// show it, because the optimistic flag silently flipping back is otherwise
  /// indistinguishable from the tap never registering.
  Future<String?> pin(AccordClient client, String messageId) async {
    _setPinned(messageId, true);
    final result = await client.messages.pin(channelId, messageId);
    if (!ref.mounted) return null;
    if (!result.ok) {
      debugPrint('Failed to pin $messageId: ${result.error}');
      _setPinned(messageId, false);
      return result.errorMessageOr('Failed to pin message.');
    }
    return null;
  }

  /// Unpins [messageId] in this channel, optimistically clearing its `pinned`
  /// flag (reverted on failure). Returns null on success, or the reason it
  /// failed — see [pin].
  Future<String?> unpin(AccordClient client, String messageId) async {
    _setPinned(messageId, false);
    final result = await client.messages.unpin(channelId, messageId);
    if (!ref.mounted) return null;
    if (!result.ok) {
      debugPrint('Failed to unpin $messageId: ${result.error}');
      _setPinned(messageId, true);
      return result.errorMessageOr('Failed to unpin message.');
    }
    return null;
  }

  void _setPinned(String messageId, bool pinned) {
    final current = state;
    if (current == null) return;
    final message = current.firstWhereOrNull((m) => m.id == messageId);
    if (message == null || message.pinned == pinned) return;
    message.pinned = pinned;
    _history.patch(messageId, (m) => m.pinned = pinned);
    state = [...current];
  }

  /// Edits [messageId] to [content] via `messages.edit`, optimistically
  /// applying the result (the gateway echo is then a no-op). Returns true on
  /// success.
  Future<bool> edit(
    AccordClient client,
    String messageId,
    String content,
  ) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return false;
    final result = await client.messages.edit(channelId, messageId, {
      'content': trimmed,
    });
    if (!ref.mounted) return false;
    if (!result.ok) {
      debugPrint('Failed to edit message $messageId: ${result.error}');
      return false;
    }
    final message = result.data;
    if (message is AccordMessage) updateMessage(message);
    return true;
  }

  /// Deletes [messageId] via `messages.delete`, optimistically removing it.
  /// Returns true on success.
  Future<bool> delete(AccordClient client, String messageId) async {
    final result = await client.messages.delete(channelId, messageId);
    if (!ref.mounted) return false;
    if (!result.ok) {
      debugPrint('Failed to delete message $messageId: ${result.error}');
      return false;
    }
    removeMessage(messageId);
    return true;
  }

  /// Bulk-deletes [messageIds] via `messages.bulkDelete`, optimistically
  /// removing them. The endpoint requires 2–100 ids; a single id falls back to
  /// [delete]. Returns true on success.
  Future<bool> bulkDelete(AccordClient client, List<String> messageIds) async {
    if (messageIds.isEmpty) return false;
    if (messageIds.length == 1) return delete(client, messageIds.first);
    final result = await client.messages.bulkDelete(channelId, messageIds);
    if (!ref.mounted) return false;
    if (!result.ok) {
      debugPrint('Failed to bulk-delete in $channelId: ${result.error}');
      return false;
    }
    for (final id in messageIds) {
      _history.remove(id);
    }
    final current = state;
    if (current != null) {
      final ids = messageIds.toSet();
      state = current.where((m) => !ids.contains(m.id)).toList();
    }
    return true;
  }

  /// Sends [content] plus file [files] to this channel via
  /// `messages.createWithAttachments`. Each file is a map with `filename`,
  /// `content` (bytes) and optional `content_type`. Falls back to
  /// `messages.create` (the same call [send] makes) when there are no files.
  ///
  /// Returns null on success, or the failure message to show the user. The
  /// server's own reason is passed through — a rejected upload (too large, no
  /// `attach_files` permission, unsupported type, or an AutoMod rule that
  /// refuses the file up front with a 400) is otherwise indistinguishable
  /// from a dead Send button.
  ///
  /// A `202 Accepted` is a success: the message exists with its text, and the
  /// attachments AutoMod is still scanning are listed by upload ID rather than
  /// present on the message. Those IDs go to [PendingUploadsController] so the
  /// row shows a processing placeholder; the message is never re-sent just
  /// because its attachment list came back short.
  Future<SendFailure?> sendWithAttachments(
    AccordClient client,
    String content,
    List<Map<String, dynamic>> files, {
    String? replyTo,
  }) async {
    if (files.isEmpty) {
      return _createMessage(client, content, replyTo: replyTo);
    }
    final data = <String, dynamic>{'content': content.trim()};
    if (replyTo != null) data['reply_to'] = replyTo;

    final result = await client.messages.createWithAttachments(
      channelId,
      data,
      files,
    );
    if (!ref.mounted) return const SendFailure('Message view closed.');
    if (!result.ok) {
      debugPrint('Failed to send attachments to $channelId: ${result.error}');
      return SendFailure.fromResult(result, 'Failed to send attachments.');
    }
    final upload = result.data;
    if (upload is AccordMessageUpload) {
      if (hasMoreNewer) {
        unawaited(reload(client));
      } else {
        addMessage(upload.message);
      }
      if (upload.hasPendingAttachments) {
        ref
            .read(pendingUploadsControllerProvider(serverKey).notifier)
            .track(upload.message, upload.pendingAttachmentIds, client: client);
      }
    }
    return null;
  }

  /// Appends a newly-received message, ignoring duplicates (e.g. the gateway
  /// echo of a message we just sent).
  void addMessage(AccordMessage message) {
    if (hasMoreNewer) return;
    final current = state ?? const <AccordMessage>[];
    if (current.any((m) => m.id == message.id)) return;
    _history.add(message);
    state = [...current, message];
  }

  void updateMessage(AccordMessage message) {
    // Edits don't carry viewer-local poll/reaction state or super reactions;
    // they're kept in sync by their own events.
    final previous = state?.firstWhereOrNull((m) => m.id == message.id);
    if (previous != null) {
      keepViewerState(message, previous);
      if (message.superReactions.isEmpty) {
        message.superReactions = [...previous.superReactions];
      }
    }
    _history.update(message);
    final next = state?.replaceById(message, (m) => m.id);
    if (next != null) state = next;
  }

  void removeMessage(String messageId) {
    _history.remove(messageId);
    final current = state;
    if (current == null) return;
    state = current.removeById(messageId, (m) => m.id);
  }

  // ── Super reactions ────────────────────────────────────────────────────────

  /// Applies a super reaction change: a `super_reaction.*` event, or our own
  /// optimistic toggle (whose echo is then a no-op).
  void applySuperReaction(
    String messageId,
    String emoji, {
    required bool added,
    required bool isOwn,
  }) {
    final current = state;
    final message = current?.firstWhereOrNull((m) => m.id == messageId);
    if (current == null || message == null) return;
    final key = _superReactionKey(emoji);
    final list = [...message.superReactions];
    final i = list.indexWhere((r) => _superReactionKey(r.emoji) == key);
    final existing = i < 0 ? null : list[i];
    final next = applySuperReactionChange(
      existing,
      key,
      added: added,
      isOwn: isOwn,
    );
    if (identical(next, existing)) return;
    if (i < 0) {
      list.add(next!);
    } else if (next == null) {
      list.removeAt(i);
    } else {
      list[i] = next;
    }
    message.superReactions = list;
    state = [...current];
  }

  /// Adds or removes our super reaction [emoji] (a reaction token), reverting
  /// on failure. Returns null on success, or why it failed.
  Future<String?> toggleSuperReaction(
    AccordClient client,
    String messageId,
    String emoji,
  ) async {
    final message = state?.firstWhereOrNull((m) => m.id == messageId);
    if (message == null) return null;
    final key = _superReactionKey(emoji);
    final adding =
        !(message.superReactions
                .firstWhereOrNull((r) => _superReactionKey(r.emoji) == key)
                ?.me ??
            false);
    applySuperReaction(messageId, key, added: adding, isOwn: true);
    final result = adding
        ? await client.reactions.addSuper(channelId, messageId, key)
        : await client.reactions.removeSuper(channelId, messageId, key);
    if (!ref.mounted) return null;
    if (!result.ok) {
      debugPrint(
        'Failed to toggle super reaction on $messageId: ${result.error}',
      );
      applySuperReaction(messageId, key, added: !adding, isOwn: true);
      return result.errorMessageOr(
        adding ? 'Failed to super react.' : 'Failed to remove super reaction.',
      );
    }
    return null;
  }

  String _superReactionKey(String emoji) {
    final parsed = parseEmojiToken(emoji);
    if (parsed.id != null) return emoji;
    return resolveEmojiGlyph(parsed.name);
  }

  // ── Reactions ──────────────────────────────────────────────────────────────

  /// Adds or removes the current user's [emojiName] reaction on [messageId],
  /// flipping based on whether it currently includes us. Optimistically updates
  /// the cache, then reverts if the REST call fails (the gateway echo is then a
  /// no-op).
  ///
  /// [emojiName] is the bare name (unicode char, or the custom emoji's name);
  /// [emojiId] is set for custom emoji. The REST API expects the token
  /// `name:id` for custom emoji, but aggregates are matched/stored by name
  /// (the form the gateway echoes back).
  ///
  /// Returns null on success, or the reason the toggle failed — the caller must
  /// show it, because the optimistic badge silently disappearing again is
  /// otherwise indistinguishable from the tap never registering.
  Future<String?> toggleReaction(
    AccordClient client,
    String messageId,
    String emojiName, {
    String? emojiId,
  }) async {
    final message = state?.firstWhereOrNull((m) => m.id == messageId);
    if (message == null) return null;
    final existing = message.reactions?.firstWhereOrNull(
      (r) => _emojiName(r) == _emojiKey(emojiName, emojiId),
    );
    final adding = !(existing?.includesMe ?? false);
    final token = emojiId == null
        ? resolveEmojiGlyph(emojiName)
        : '$emojiName:$emojiId';

    applyReaction(
      messageId,
      emojiName,
      added: adding,
      isOwn: true,
      emojiId: emojiId,
    );

    final result = adding
        ? await client.reactions.add(channelId, messageId, token)
        : await client.reactions.removeOwn(channelId, messageId, token);
    if (!ref.mounted) return null;
    if (!result.ok) {
      debugPrint('Failed to toggle reaction on $messageId: ${result.error}');
      // Revert the optimistic change.
      applyReaction(
        messageId,
        emojiName,
        added: !adding,
        isOwn: true,
        emojiId: emojiId,
      );
      return result.errorMessageOr(
        adding ? 'Failed to add reaction.' : 'Failed to remove reaction.',
      );
    }
    return null;
  }

  /// Lists the users who reacted to [messageId] with [emojiName] (custom emoji
  /// pass [emojiId]). Lazy — called when the reactor popup opens. Returns an
  /// empty list on failure.
  Future<List<AccordUser>> reactionUsers(
    AccordClient client,
    String messageId,
    String emojiName, {
    String? emojiId,
  }) async {
    final token = emojiId == null
        ? resolveEmojiGlyph(emojiName)
        : '$emojiName:$emojiId';
    final result = await client.reactions.listUsers(
      channelId,
      messageId,
      token,
      query: {'limit': 100},
    );
    if (!ref.mounted) return const [];
    if (!result.ok) {
      debugPrint('Failed to list reactors for $messageId: ${result.error}');
      return const [];
    }
    final data = result.data;
    if (data is! List) return const [];
    // The endpoint returns bare user-id strings, not user objects — resolve each
    // to an AccordUser, falling back to an id-only stub if the fetch fails so the
    // reactor still appears (and the list matches the badge count).
    final users = ref.read(accordUsersControllerProvider(serverKey).notifier);
    final resolved = <Future<AccordUser>>[];
    for (final item in data) {
      if (item is AccordUser) {
        if (item.id.isEmpty) continue;
        users.upsert(item, client: client);
        resolved.add(Future.value(item));
        continue;
      }
      final id = item.toString();
      if (id.isEmpty) continue;
      resolved.add(
        users
            .resolve(id, client: client)
            .then((user) => user ?? AccordUser(id: id)),
      );
    }
    return Future.wait(resolved);
  }

  /// Applies a reaction add/remove to [messageId]'s aggregate counts. Used both
  /// for optimistic local toggles ([isOwn] true) and for gateway echoes of
  /// other users' reactions ([isOwn] reflects whether the actor is us).
  void applyReaction(
    String messageId,
    String emojiName, {
    required bool added,
    required bool isOwn,
    String? emojiId,
    String? userId,
  }) {
    final key = _emojiKey(emojiName, emojiId);
    // Journal before the cache checks: a message missing from the cache may
    // be in the snapshot being fetched.
    _journalReaction(
      messageId,
      ReactionDelta(
        key: key,
        emoji: {'id': emojiId, 'name': key},
        actor: isOwn ? selfReactor : userId,
        added: added,
      ),
    );
    final current = state;
    if (current == null) return;
    final message = current.firstWhereOrNull((m) => m.id == messageId);
    if (message == null) return;

    final reactions = [...(message.reactions ?? const <AccordReaction>[])];
    final index = reactions.indexWhere((r) => _emojiName(r) == key);

    if (added) {
      if (index >= 0) {
        final r = reactions[index];
        if (isOwn && r.includesMe) return; // already counted
        r.count += 1;
        if (isOwn) r.includesMe = true;
      } else {
        reactions.add(
          AccordReaction(
            // Store the canonical key (glyph for unicode) so an optimistic pill
            // and its later gateway echo dedup to one — see [_emojiKey].
            emoji: {'id': emojiId, 'name': key},
            count: 1,
            includesMe: isOwn,
          ),
        );
      }
    } else {
      if (index < 0) return;
      final r = reactions[index];
      if (isOwn && !r.includesMe) return; // nothing of ours to remove
      r.count = r.count > 0 ? r.count - 1 : 0;
      if (isOwn) r.includesMe = false;
      if (r.count <= 0) reactions.removeAt(index);
    }

    message.reactions = reactions;
    state = [...current];
  }

  /// Removes a single emoji's reactions from [messageId] (gateway
  /// `reaction.clear_emoji`).
  void clearReactionEmoji(String messageId, String emojiName) {
    final key = _emojiKey(emojiName, null);
    _journalReaction(messageId, ReactionClear(key));
    final current = state;
    if (current == null) return;
    final message = current.firstWhereOrNull((m) => m.id == messageId);
    if (message?.reactions == null) return;
    message!.reactions = message.reactions!
        .where((r) => _emojiName(r) != key)
        .toList();
    state = [...current];
  }

  /// Removes all reactions from [messageId] (gateway `reaction.clear`).
  void clearReactions(String messageId) {
    _journalReaction(messageId, const ReactionClear());
    final current = state;
    if (current == null) return;
    final message = current.firstWhereOrNull((m) => m.id == messageId);
    if (message == null) return;
    message.reactions = <AccordReaction>[];
    state = [...current];
  }

  // ── Reaction reconciliation ───────────────────────────────────────────────
  // A reaction event that arrives while a history page or a reactor listing
  // is in flight is recorded per user and replayed onto the fetched copy, so
  // server reactions the event did not touch survive and the event is never
  // counted twice. See reaction_journal.dart.

  /// The reactor listing in flight per (message, emoji). Only this one may
  /// settle that emoji.
  final _reactorRefreshes = <(String, String), _ReactorRefresh>{};
  int _reactorSession = 0;

  /// Advanced each time a newest-page snapshot is published. A reactor listing
  /// settles only the snapshot it was started for. A newer snapshot already
  /// includes every change the older listing was started for, and replacing
  /// it with that listing (which may finish later) would bring back an old
  /// count.
  int _snapshotGeneration = 0;

  /// Reactor listings larger than this are truncated and cannot be trusted as
  /// a full set; the server count then stands.
  static const _reactorLimit = 100;

  void _resetReactorRefreshes() {
    _reactorSession++;
    _reactorRefreshes.clear();
  }

  void _journalReaction(String messageId, ReactionOp op) {
    _history.recordReaction(messageId, op);
    for (final entry in _reactorRefreshes.entries) {
      final (id, key) = entry.key;
      if (id == messageId && op.touches(key)) entry.value.ops.add(op);
    }
  }

  /// Replays the reaction changes journaled during the fetch onto [rows].
  /// Returns the emojis whose other-user changes need the reactor listing.
  /// Each carries the fetch's changes for it, to replay onto the listing too.
  List<_PendingRefresh> _replayReactions(List<AccordMessage> rows) {
    final pending = <_PendingRefresh>[];
    for (final row in rows) {
      final ops = _history.reactionOps(row.id);
      if (ops.isEmpty) continue;
      for (final p in replayReactionOps(row, ops, _emojiName)) {
        pending.add((
          messageId: row.id,
          key: p.key,
          emoji: p.emoji,
          ops: [...ops.where((op) => op.touches(p.key))],
        ));
      }
    }
    return pending;
  }

  void _refreshReactors(AccordClient client, List<_PendingRefresh> pending) {
    for (final p in pending) {
      unawaited(_refreshReactor(client, p.messageId, p.key, p.emoji, p.ops));
    }
  }

  /// Settles one emoji's aggregate from the server's reactor list, with the
  /// changes received since the request replayed per user on top.
  Future<void> _refreshReactor(
    AccordClient client,
    String messageId,
    String key,
    Map<String, dynamic> emoji,
    List<ReactionOp> earlier,
  ) async {
    final id = (messageId, key);
    // One in flight for the same snapshot already journals every change since
    // it started. One started for an older snapshot is replaced: its result
    // can no longer be applied.
    if (_reactorRefreshes[id]?.generation == _snapshotGeneration) return;
    // The fetch's changes are replayed too. The listing is requested after
    // they arrived, so replaying them per user is idempotent.
    final refresh = _reactorRefreshes[id] = _ReactorRefresh(
      _snapshotGeneration,
      [...earlier],
    );
    final ops = refresh.ops;
    final session = _reactorSession;
    try {
      final emojiId = emoji['id']?.toString();
      final token = emojiId != null && emojiId.isNotEmpty
          ? '$key:$emojiId'
          : resolveEmojiGlyph(key);
      final result = await client.reactions.listUsers(
        channelId,
        messageId,
        token,
        query: {'limit': _reactorLimit},
      );
      if (!ref.mounted ||
          session != _reactorSession ||
          !ref.isCurrentAccordClient(serverKey, client)) {
        return;
      }
      // A newer snapshot, or a newer listing for this emoji, has won.
      if (!identical(_reactorRefreshes[id], refresh) ||
          refresh.generation != _snapshotGeneration) {
        return;
      }
      final data = result.data;
      if (!result.ok || data is! List) {
        debugPrint('Failed to list reactors for $messageId: ${result.error}');
        return;
      }
      if (data.length >= _reactorLimit) return;
      final reactors = <String>{
        for (final item in data)
          if (item is AccordUser ? item.id : item.toString() case final uid
              when uid.isNotEmpty)
            _isSelf(uid) ? selfReactor : uid,
      };
      _setReactors(
        messageId,
        key,
        emoji,
        replayOntoReactors(reactors, ops, key),
      );
    } finally {
      if (session == _reactorSession &&
          identical(_reactorRefreshes[id], refresh)) {
        _reactorRefreshes.remove(id);
      }
    }
  }

  bool _isSelf(String userId) {
    final auth = ref.read(accordAuthProvider);
    return auth is AccordAuthLoggedIn &&
        isSameUser(
          userId,
          auth.session.userId,
          localDomain: auth.session.server.homeDomain,
        );
  }

  void _setReactors(
    String messageId,
    String key,
    Map<String, dynamic> emoji,
    Set<String> reactors,
  ) {
    final current = state;
    if (current == null) return;
    final message = current.firstWhereOrNull((m) => m.id == messageId);
    if (message == null) return;
    final reactions = [...(message.reactions ?? const <AccordReaction>[])];
    final index = reactions.indexWhere((r) => _emojiName(r) == key);
    if (reactors.isEmpty) {
      if (index < 0) return;
      reactions.removeAt(index);
    } else {
      final settled = AccordReaction(
        emoji: index < 0 ? Map.of(emoji) : reactions[index].emoji,
        count: reactors.length,
        includesMe: reactors.contains(selfReactor),
      );
      if (index < 0) {
        reactions.add(settled);
      } else {
        reactions[index] = settled;
      }
    }
    message.reactions = reactions;
    state = [...current];
  }

  // Dedup/match key for a reaction.
  String _emojiName(AccordReaction r) =>
      _emojiKey(r.emoji['name']?.toString() ?? '', r.emoji['id']?.toString());

  // Canonical dedup key for an emoji reference. Custom emoji key on their name
  // (the id is carried separately, and may arrive baked into the name as
  // `name:id` when the source didn't split it — strip it). Unicode emoji key on
  // their glyph: the picker hands us a shortcode (`hamburger`) while the gateway
  // echoes the glyph (`🍔`), so without resolving both to the glyph an optimistic
  // pill and its echo wouldn't match, leaving two pills for one reaction.
  String _emojiKey(String name, String? id) {
    if (id != null && id.isNotEmpty) return name;
    return resolveEmojiGlyph(parseEmojiToken(name).name);
  }
}

/// One super reaction aggregate after a change: [current] itself when nothing
/// changes (our own echo), null once it's gone.
AccordSuperReaction? applySuperReactionChange(
  AccordSuperReaction? current,
  String emoji, {
  required bool added,
  required bool isOwn,
}) {
  if (added) {
    if (current == null) {
      return AccordSuperReaction(emoji: emoji, count: 1, me: isOwn);
    }
    if (isOwn && current.me) return current;
    return AccordSuperReaction(
      emoji: emoji,
      count: current.count + 1,
      me: current.me || isOwn,
    );
  }
  if (current == null || (isOwn && !current.me)) return current;
  if (current.count <= 1) return null;
  return AccordSuperReaction(
    emoji: emoji,
    count: current.count - 1,
    me: isOwn ? false : current.me,
  );
}

/// Carries per-viewer state that a broadcast `message.update` omits from the
/// copy already shown: an update without reactions keeps the known ones, and a
/// poll broadcast (counts only) keeps which answers the signed-in user picked.
void keepViewerState(AccordMessage next, AccordMessage previous) {
  next.reactions ??= previous.reactions;
  final poll = next.poll;
  final previousPoll = previous.poll;
  if (poll != null && previousPoll != null) poll.adoptMineFrom(previousPoll);
}
