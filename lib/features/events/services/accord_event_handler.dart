import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/read_state.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/controllers/dm_channels.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/events/controllers/presence.dart';
import 'package:bonfire/features/events/services/accord_message_events.dart';
import 'package:bonfire/features/events/services/accord_ready_sync.dart';
import 'package:bonfire/features/experiences/controllers/turns.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/controllers/profile_extras.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/controllers/app_commands.dart';
import 'package:bonfire/features/messaging/controllers/forum_posts.dart';
import 'package:bonfire/features/messaging/controllers/pending_uploads.dart';
import 'package:bonfire/features/messaging/controllers/space_stickers.dart';
import 'package:bonfire/features/messaging/controllers/thread_replies.dart';
import 'package:bonfire/features/notifications/services/notification.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/features/voice/controllers/call.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/spaces/controllers/space_events.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/event_logic.dart';
import 'package:bonfire/features/spaces/utils/leave_space.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Subscribes a freshly-built [AccordClient]'s gateway streams to Riverpod
/// state. Every connected server has its own client and subscription;
/// [serverKey] identifies the connection (`userId@baseUrl`), and [isActive]
/// reports whether it is the one currently driving the panes.
///
/// Space-list events feed the per-connection cache in `ConnectionsController`
/// for *every* server so the rail can render everyone's spaces at once. The
/// active connection additionally writes the shared `spaces`/`space` controllers
/// and the per-channel/-space pane caches; background connections skip those to
/// avoid clobbering the visible panes (snowflake IDs are per-server and can
/// collide). Returns a disposer that cancels every subscription.
VoidCallback handleAccordEvents(
  Ref ref,
  AccordClient client, {
  required String serverKey,
  required String currentUserId,
  required String selfDomain,
  required bool Function() isActive,
}) {
  final subs = <StreamSubscription<dynamic>>[];
  var disposed = false;
  var lifecycleEpoch = 0;
  var verifyingEpoch = -1;

  void setConnection(ConnectionStatus status) => ref
      .read(connectionsControllerProvider.notifier)
      .setStatus(serverKey, status);

  Future<void> verifySessionAfterRejection() async {
    if (verifyingEpoch == lifecycleEpoch) return;
    final epoch = ++lifecycleEpoch;
    verifyingEpoch = epoch;
    var unauthorized = false;
    try {
      // The gateway rejected IDENTIFY (close 4004): either the token is dead
      // or the server is struggling. One authenticated REST call tells them
      // apart — a 401 fires AccordRest's onUnauthorized hook to sign out
      // cleanly, while network/5xx errors mark the connection disconnected so
      // the UI surfaces "Server unreachable".
      final result = await client.users.getMe();
      unauthorized = result.statusCode == 401;
    } on Object catch (error) {
      debugPrint('Failed to verify session after 4004 disconnect: $error');
    } finally {
      if (verifyingEpoch == epoch) verifyingEpoch = -1;
    }
    if (disposed || unauthorized || lifecycleEpoch != epoch) return;
    setConnection(ConnectionStatus.disconnected);
  }

  subs.add(
    client.onExperienceSession.listen((data) {
      try {
        final session = AccordExperienceSession.fromJson(data);
        ref
            .read(experienceTurnsProvider.notifier)
            .update(serverKey, currentUserId, session);
      } on Object catch (error) {
        debugPrint('Invalid experience update: $error');
      }
    }),
  );
  // ── Connection lifecycle ─────────────────────────────────────────────────
  subs.add(
    client.onConnected.listen((_) {
      lifecycleEpoch++;
      setConnection(ConnectionStatus.connected);
    }),
  );
  void resolveMissingVoiceUsers() {
    final cache = ref.read(voiceStatesControllerProvider(serverKey));
    final users = ref.read(accordUsersControllerProvider(serverKey).notifier);
    for (final bucket in cache.values) {
      for (final userId in bucket.keys) {
        if (users.cached(userId) == null) {
          unawaited(users.resolve(userId, client: client));
        }
      }
    }
  }

  // A successful RESUME replays missed events and sends `resumed` instead of a
  // new READY. The earlier READY's state is still valid, so the connection is
  // ready again; otherwise views waiting for `ready` would spin forever.
  subs.add(
    client.onResumed.listen((_) {
      lifecycleEpoch++;
      setConnection(ConnectionStatus.ready);
      // Retry any voice participant whose profile fetch failed transiently
      // during the outage before the socket came back.
      resolveMissingVoiceUsers();
    }),
  );
  subs.add(
    client.onReconnecting.listen((_) {
      lifecycleEpoch++;
      setConnection(ConnectionStatus.reconnecting);
    }),
  );
  subs.add(
    client.onDisconnected.listen((info) {
      debugPrint('Accord gateway disconnected: ${info.code} ${info.reason}');
      if (info.code == 4004) {
        unawaited(verifySessionAfterRejection());
        return;
      }
      lifecycleEpoch++;
      setConnection(ConnectionStatus.disconnected);
    }),
  );

  // ── Initial sync ─────────────────────────────────────────────────────────
  var hadReady = false;
  subs.add(
    client.onReady.listen((data) async {
      lifecycleEpoch++;
      setConnection(ConnectionStatus.ready);
      // READY's unread list is authoritative: it persists badges across a cold
      // start and lights up servers the user hasn't opened, so every connection
      // hydrates from it on every (re)connect.
      hydrateReadStateFromReady(ref, data, serverKey: serverKey);
      ref
          .read(readStateControllerProvider(serverKey).notifier)
          .retryPending(client);
      seedPresencesFromReady(
        ref,
        data,
        serverKey: serverKey,
        homeDomain: selfDomain,
      );
      // Blocked accounts drive the message filter and READY doesn't carry
      // relationships, so every connection fetches them here.
      unawaited(
        ref
            .read(blockedUsersControllerProvider(serverKey).notifier)
            .refresh(client),
      );
      // Held uploads (persisted per connection) may have been decided while we
      // were away, and a fresh session replays nothing: ask about each once.
      unawaited(
        ref
            .read(pendingUploadsControllerProvider(serverKey).notifier)
            .reconcile(client),
      );
      registerDeviceOnReady(ref, client, serverKey: serverKey);
      seedUsersFromReady(ref, data, serverKey: serverKey);
      seedVoiceStatesFromReady(ref, data, serverKey: serverKey);
      resolveMissingVoiceUsers();
      // A READY after the first is a re-identify on a fresh session, which
      // replays nothing, so re-fetch every open pane (the active server's).
      if (hadReady && isActive()) {
        for (final key in [...activeMemberSpaces]) {
          if (key.serverKey != serverKey) continue;
          unawaited(
            ref
                .read(
                  accordMembersControllerProvider(
                    key.serverKey,
                    key.spaceId,
                  ).notifier,
                )
                .reload(client),
          );
        }
        for (final key in [...activeMessageChannels]) {
          if (key.serverKey != serverKey) continue;
          unawaited(
            ref
                .read(
                  accordMessagesControllerProvider(
                    key.serverKey,
                    key.channelId,
                  ).notifier,
                )
                .reload(client),
          );
        }
        for (final key in [...activeThreadReplies]) {
          if (key.serverKey != serverKey) continue;
          unawaited(
            ref
                .read(
                  threadRepliesControllerProvider(
                    key.serverKey,
                    key.channelId,
                    key.rootId,
                  ).notifier,
                )
                .reload(client),
          );
        }
        for (final key in [...activeForumChannels]) {
          if (key.serverKey != serverKey) continue;
          unawaited(
            ref
                .read(
                  forumPostsControllerProvider(
                    key.serverKey,
                    key.channelId,
                  ).notifier,
                )
                .reload(client),
          );
        }
      }
      // Mark the session and supersede history before waiting for unrelated
      // space loading. Another READY (or an old page) may arrive during it.
      hadReady = true;
      await loadSpaces(ref, client, serverKey: serverKey, isActive: isActive);
    }),
  );

  // ── Presence (every connection) ──────────────────────────────────────────
  // Never gated on [isActive]: the gateway only re-sends presence in READY.
  // [selfDomain] lets the cache key bare wire IDs like qualified member IDs.
  subs.add(
    client.onPresenceUpdate.listen((presence) {
      ref
          .read(presenceControllerProvider(serverKey).notifier)
          .upsert(presence, homeDomain: selfDomain);
    }),
  );

  // ── Blocked accounts (message filter) ────────────────────────────────────
  // A block made on another device has to reach this one, or the account it
  // silenced keeps appearing here. The relationship events carry no reliable
  // "which user" for a removal, so each one re-reads the authoritative list —
  // they are rare enough that the extra request doesn't matter.
  void refreshBlocked() {
    unawaited(
      ref
          .read(blockedUsersControllerProvider(serverKey).notifier)
          .refresh(client),
    );
  }

  subs.add(client.onRelationshipAdd.listen((_) => refreshBlocked()));
  subs.add(client.onRelationshipUpdate.listen((_) => refreshBlocked()));
  subs.add(client.onRelationshipRemove.listen((_) => refreshBlocked()));

  // ── Profile extras & private notes ───────────────────────────────────────
  // Refresh cached profile extras when a user updates their pronouns/theme or
  // when another session edits one of our private notes.
  subs.add(
    client.onRawEvent.listen((event) {
      if (event.type != 'user.profile_update' &&
          event.type != 'user.note_update') {
        return;
      }
      final userId = event.data['user_id']?.toString();
      if (userId == null || userId.isEmpty) return;
      ref.invalidate(profileExtrasProvider(serverKey, userId));
      if (isActive() && serverKey.isNotEmpty) {
        ref.invalidate(profileExtrasProvider('', userId));
      }
    }),
  );

  // ── User cache (profile changes) ─────────────────────────────────────────
  // `user.update` refreshes the per-server user cache and the user embedded in
  // each open space's member records; per-space nickname/avatar overrides stay
  // on the member. accordserver doesn't emit it yet (#193).
  subs.add(
    client.onUserUpdate.listen((user) {
      if (user.id.isEmpty) return;
      ref
          .read(accordUsersControllerProvider(serverKey).notifier)
          .upsert(user, client: client);
      for (final key in [...activeMemberSpaces]) {
        if (key.serverKey != serverKey) continue;
        ref
            .read(
              accordMembersControllerProvider(
                key.serverKey,
                key.spaceId,
              ).notifier,
            )
            .applyUserUpdate(user);
      }
    }),
  );

  // ── Voice state cache ────────────────────────────────────────────────────
  // Voice-state caches are server scoped because snowflake IDs can collide.
  // Never gate cache updates on [isActive]: a leave event arriving while we're
  // viewing another server must still clear this server's cache, or the user
  // lingers as a stale ghost participant until app restart.
  subs.add(
    client.onVoiceStateUpdate.listen((vs) {
      final me = currentUserId;
      final voice = ref.read(voiceControllerProvider);
      final isVoiceServer =
          serverKey == voice.serverKey ||
          (voice.serverKey == null && isActive());

      // A peer joining the DM channel we're ringing means our call connected;
      // drop the "Calling…" state. No-ops unless this matches our outgoing call,
      // so it's safe to run regardless of which server is active.
      if (vs.userId != me && vs.channelId != null) {
        ref.read(callControllerProvider.notifier).markAnswered(vs.channelId!);
      }

      final cache = ref.read(voiceStatesControllerProvider(serverKey));
      final previousChannel = _channelOf(cache, vs.userId);
      ref.read(voiceStatesControllerProvider(serverKey).notifier).upsert(vs);

      // Proactively resolve arriving participants against this server's own
      // client so background connections never fall back to raw IDs or query
      // the wrong server when switched into view.
      final channelId = vs.channelId;
      if (channelId != null && channelId.isNotEmpty && vs.userId.isNotEmpty) {
        final users = ref.read(
          accordUsersControllerProvider(serverKey).notifier,
        );
        if (users.cached(vs.userId) == null) {
          unawaited(users.resolve(vs.userId, client: client));
        }
      }

      if (isVoiceServer) {
        soundManager.playForVoiceState(
          isSelf: vs.userId == me,
          joinedChannel: vs.channelId,
          leftChannel: previousChannel,
          myVoiceChannel: voice.channelId,
        );
        // Our own channel becoming null means the server removed us from voice —
        // tear the session down locally. Only react when the channel we *left*
        // is the one we currently believe we're in (or when the cache had no
        // prior entry for our pinned server); otherwise this is the stale
        // "left old channel" echo from a channel switch, and acting on it would
        // kill the channel we just joined.
        if (vs.userId == me &&
            vs.channelId == null &&
            voice.channelId != null &&
            (previousChannel == voice.channelId ||
                (previousChannel == null && serverKey == voice.serverKey))) {
          ref
              .read(voiceControllerProvider.notifier)
              .handleForcedDisconnect(previousChannel ?? voice.channelId);
        }
        if (vs.userId == me && vs.channelId != null) {
          ref.read(voiceControllerProvider.notifier).applyServerFlags(vs);
        }
      }
    }),
  );

  // ── Voice server update ──────────────────────────────────────────────────
  // Fresh LiveKit credentials (token refresh / SFU migration) for the channel
  // we're (re)connecting to. Honored for the active server and for the server
  // our pinned voice session lives on, so a mid-call server switch doesn't drop
  // the reconnect signal.
  subs.add(
    client.onVoiceServerUpdate.listen((info) {
      final isVoiceServer =
          serverKey == ref.read(voiceControllerProvider).serverKey;
      if (!isActive() && !isVoiceServer) return;
      ref
          .read(voiceControllerProvider.notifier)
          .handleServerUpdate(info, serverKey: serverKey);
    }),
  );

  // ── Scheduled events ─────────────────────────────────────────────────────
  // Kept in sync for active/loaded spaces; an interested member is notified
  // when an event transitions to active.
  subs.add(
    client.onRawEvent.listen((event) {
      if (!event.type.startsWith('scheduled_event.')) return;
      final data = event.data;
      final spaceId = asStringOrNull(data['space_id']);
      if (spaceId == null || spaceId.isEmpty) return;
      final provider = spaceEventsControllerProvider(serverKey, spaceId);
      if (!isActive() && !ref.exists(provider)) return;
      final controller = ref.read(provider.notifier);
      switch (event.type) {
        case 'scheduled_event.create' || 'scheduled_event.update':
          final next = AccordScheduledEvent.fromJson(data);
          final previous = ref
              .read(provider)
              ?.where((e) => e.id == next.id)
              .firstOrNull;
          if (next.isActive &&
              previous != null &&
              !previous.isActive &&
              previous.interested == true) {
            final description = next.description?.trim() ?? '';
            unawaited(
              showEventNotification(
                title: 'Starting now: ${next.name}',
                body: description.isNotEmpty
                    ? description
                    : 'An event you are interested in.',
              ),
            );
          }
          if (eventIsOpen(next)) {
            controller.upsert(next);
          } else {
            controller.remove(next.id);
          }
        case 'scheduled_event.delete':
          final id = asStringOrNull(data['id']);
          if (id != null && id.isNotEmpty) controller.remove(id);
        case 'scheduled_event.user_add' || 'scheduled_event.user_remove':
          final eventId = asStringOrNull(data['event_id']);
          final userId = asStringOrNull(data['user_id']);
          if (eventId != null && eventId.isNotEmpty) {
            controller.applyInterest(
              eventId,
              added: event.type == 'scheduled_event.user_add',
              mine: userId == currentUserId,
            );
          }
      }
    }),
  );

  // ── Slash commands and components ────────────────────────────────────────
  // A bot answered one of our interactions; a bot's command list changed.
  subs.add(
    client.onRawEvent.listen((event) {
      switch (event.type) {
        case 'interaction.success':
          final id = event.data['id'];
          if (id is String) {
            ref
                .read(interactionTrackerProvider.notifier)
                .succeeded(id, serverKey: serverKey);
          }
        case 'application_commands.update':
          final spaceId = event.data['space_id'];
          if (spaceId is String && isActive()) {
            final provider = spaceCommandsControllerProvider(
              serverKey,
              spaceId,
            );
            if (ref.exists(provider)) {
              unawaited(ref.read(provider.notifier).reload(client));
            }
          }
      }
    }),
  );

  // ── Stickers ─────────────────────────────────────────────────────────────
  // Only mutate spaces whose sticker cache has already been opened; unopened
  // spaces fetch the authoritative list on first watch.
  void upsertSticker(AccordSticker sticker) {
    final spaceId = sticker.spaceId;
    if (spaceId == null || spaceId.isEmpty) return;
    final provider = spaceStickersControllerProvider(serverKey, spaceId);
    if (!ref.exists(provider)) return;
    ref.read(provider.notifier).upsert(sticker);
  }

  subs.add(client.onStickerCreate.listen(upsertSticker));
  subs.add(client.onStickerUpdate.listen(upsertSticker));
  subs.add(
    client.onStickerDelete.listen((data) {
      final spaceId = data['space_id']?.toString();
      final id = data['id']?.toString();
      if (spaceId == null || spaceId.isEmpty || id == null || id.isEmpty) {
        return;
      }
      final provider = spaceStickersControllerProvider(serverKey, spaceId);
      if (!ref.exists(provider)) return;
      ref.read(provider.notifier).remove(id);
    }),
  );

  // ── DM call signaling ────────────────────────────────────────────────────
  // The server targets `call.*` events at DM participants directly (not a
  // space), so they arrive on whichever connection owns the DM. Route them into
  // the call controller, which owns ring/accept/decline state for the whole app.
  subs.add(
    client.onCallRing.listen((sig) {
      ref
          .read(callControllerProvider.notifier)
          .handleRing(sig, serverKey, currentUserId);
      final callerId = sig.callerId;
      if (callerId != null && callerId.isNotEmpty) {
        final users = ref.read(
          accordUsersControllerProvider(serverKey).notifier,
        );
        if (users.cached(callerId) == null) {
          unawaited(users.resolve(callerId, client: client));
        }
      }
    }),
  );
  subs.add(
    client.onCallDecline.listen((sig) {
      ref.read(callControllerProvider.notifier).handleDecline(sig);
    }),
  );
  subs.add(
    client.onCallCancel.listen((sig) {
      ref.read(callControllerProvider.notifier).handleCancelOrEnd(sig);
    }),
  );
  subs.add(
    client.onCallEnd.listen((sig) {
      ref.read(callControllerProvider.notifier).handleCancelOrEnd(sig);
    }),
  );

  // ── Space cache ──────────────────────────────────────────────────────────
  // Always feed this connection's rail cache; only the active connection drives
  // the shared space controllers the panes read.
  void cacheSpace(AccordSpace space) {
    ref
        .read(connectionsControllerProvider.notifier)
        .upsertSpace(serverKey, space);
    if (!isActive()) return;
    ref.read(spacesControllerProvider.notifier).upsertSpace(space);
  }

  subs.add(client.onSpaceCreate.listen(cacheSpace));
  subs.add(client.onSpaceUpdate.listen(cacheSpace));
  subs.add(
    client.onSpaceDelete.listen((data) {
      final id = data['id']?.toString() ?? data['space_id']?.toString();
      if (id == null) return;
      forgetSpace(ref.read, serverKey, id, exists: ref.exists);
    }),
  );

  // ── Channel cache (per space, plus DM/group-DM channels) ─────────────────
  // Space channels feed the per-space channel controller; channels with no
  // space are DMs/group DMs and feed the per-server DM-channel cache so the
  // direct-messages dialog stays in sync (recipient add/remove arrive here as
  // channel.update).
  void cacheChannel(AccordChannel channel) {
    if (!isActive()) return;
    final spaceId = channel.spaceId;
    if (spaceId == null) {
      ref
          .read(dmChannelsControllerProvider(serverKey).notifier)
          .upsert(channel);
    } else {
      ref
          .read(accordChannelsControllerProvider(serverKey, spaceId).notifier)
          .upsertChannel(channel);
    }
    // Keep the open-tab strip's captured label in sync on rename; it renders
    // OpenTab.name, which is otherwise only refreshed when the tab is reopened.
    final name = channel.name;
    if (name != null) {
      ref
          .read(openTabsControllerProvider.notifier)
          .updateName('$serverKey ${channel.id}', name);
    }
  }

  subs.add(client.onChannelCreate.listen(cacheChannel));
  subs.add(client.onChannelUpdate.listen(cacheChannel));
  subs.add(
    client.onChannelDelete.listen((channel) {
      ref
          .read(voiceStatesControllerProvider(serverKey).notifier)
          .removeChannel(channel.id);
      if (!isActive()) return;
      final spaceId = channel.spaceId;
      if (spaceId == null) {
        ref
            .read(dmChannelsControllerProvider(serverKey).notifier)
            .remove(channel.id);
        return;
      }
      ref
          .read(accordChannelsControllerProvider(serverKey, spaceId).notifier)
          .removeChannel(channel.id);
    }),
  );

  // ── Messages, read state, reactions, typing ──────────────────────────────
  bindMessageEvents(
    ref,
    client,
    subs,
    serverKey: serverKey,
    currentUserId: currentUserId,
    selfDomain: selfDomain,
    isActive: isActive,
  );

  // ── Member cache (per space) ─────────────────────────────────────────────
  // Only touch spaces the UI has actually opened (see [activeMemberSpaces]) so
  // a single join event doesn't history-load every space's full member list.
  void cacheMember(AccordMember member) {
    if (!isActive()) return;
    if (!activeMemberSpaces.contains((
      serverKey: serverKey,
      spaceId: member.spaceId,
    ))) {
      return;
    }
    ref
        .read(
          accordMembersControllerProvider(serverKey, member.spaceId).notifier,
        )
        .upsertMember(member);
  }

  // ── Role cache (per space) ───────────────────────────────────────────────
  // Roles live on the AccordSpace; keep its `roles` list current so the roster,
  // name colors, and permission checks reflect server-side changes live.
  void cacheRole(Map<String, dynamic> data) {
    if (!isActive()) return;
    final spaceId = data['space_id']?.toString();
    final raw = data['role'];
    if (spaceId == null || raw is! Map) return;
    final role = AccordRole.fromJson(Map<String, dynamic>.from(raw));
    ref.read(spacesControllerProvider.notifier).upsertRole(spaceId, role);
  }

  subs.add(client.onRoleCreate.listen(cacheRole));
  subs.add(client.onRoleUpdate.listen(cacheRole));
  subs.add(
    client.onRoleDelete.listen((data) {
      if (!isActive()) return;
      final spaceId = data['space_id']?.toString();
      final roleId =
          data['role_id']?.toString() ??
          (data['role'] is Map
              ? (data['role'] as Map)['id']?.toString()
              : null);
      if (spaceId == null || roleId == null) return;
      ref.read(spacesControllerProvider.notifier).removeRole(spaceId, roleId);
    }),
  );

  subs.add(client.onMemberJoin.listen(cacheMember));
  subs.add(client.onMemberUpdate.listen(cacheMember));
  subs.add(
    client.onMemberLeave.listen((data) {
      final spaceId = data['space_id']?.toString();
      final userId =
          data['user_id']?.toString() ??
          (data['user'] is Map
              ? (data['user'] as Map)['id']?.toString()
              : null);
      if (spaceId == null || userId == null) return;
      // Our own membership ending (kicked, banned, or left on another device)
      // takes the space away on every connection, exactly like a deletion —
      // otherwise a banned user could keep browsing the stale space and DM
      // its members. Federation may qualify our ID, hence [isSameUser].
      if (isSameUser(userId, currentUserId, localDomain: selfDomain)) {
        final removedSpace =
            ref
                .read(connectionsControllerProvider)
                .connectionFor(serverKey)
                ?.spaces
                .where((s) => s.id == spaceId)
                .firstOrNull ??
            (isActive()
                ? ref
                      .read(spacesControllerProvider)
                      ?.where((s) => s.id == spaceId)
                      .firstOrNull
                : null);
        forgetSpace(ref.read, serverKey, spaceId, exists: ref.exists);
        if (removedSpace != null) {
          notifySpaceRemoval(removedSpace.name);
        }
        return;
      }
      ref
          .read(voiceStatesControllerProvider(serverKey).notifier)
          .removeUserInSpace(spaceId, userId);
      if (!isActive()) return;
      if (!activeMemberSpaces.contains((
        serverKey: serverKey,
        spaceId: spaceId,
      ))) {
        return;
      }
      ref
          .read(accordMembersControllerProvider(serverKey, spaceId).notifier)
          .removeMember(userId);
    }),
  );

  final turnNotifications = ref.read(experienceTurnsProvider.notifier);
  return () {
    disposed = true;
    // Riverpod disposal callbacks cannot synchronously mutate another provider.
    scheduleMicrotask(() => turnNotifications.clearServer(serverKey));
    for (final sub in subs) {
      sub.cancel();
    }
  };
}

/// The channel ID [userId] currently appears in within [cache], or null.
String? _channelOf(
  Map<String, Map<String, AccordVoiceState>> cache,
  String userId,
) {
  for (final entry in cache.entries) {
    if (entry.value.containsKey(userId)) return entry.key;
  }
  return null;
}

/// Re-runs the space fetch for a connection on demand — the Retry a pane offers
/// when [spacesLoadFailedProvider] is set. Clears the flag first so the pane
/// drops back to its loading state while the retry is in flight.
///
/// Exposed as a provider rather than a plain function because [loadSpaces]
/// needs a provider `Ref`, and the panes that offer the retry only hold a
/// `WidgetRef`.
final retryLoadSpacesProvider =
    Provider<Future<void> Function(AccordClient, String)>((ref) {
      return (client, serverKey) {
        ref.read(spacesLoadFailedProvider(serverKey).notifier).set(false);
        return loadSpaces(
          ref,
          client,
          serverKey: serverKey,
          isActive: () =>
              ref.read(connectionsControllerProvider).activeKey == serverKey,
        );
      };
    });
