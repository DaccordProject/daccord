import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/read_state.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Clears [channelId]'s unread badge locally *and* POSTs `channels.ack` so the
/// server's read position catches up too.
///
/// Both halves matter: the local clear hides the dot now, the ack is what stops
/// the READY payload's `unread` array from re-lighting it on the next connect.
/// The acked position is the newest of the cached history, gateway/READY
/// position, and [fallbackMessageId] (the channel's `last_message_id`). Cached
/// history may be stale after switching tabs or reconnecting, so it must never
/// take precedence over a newer known position.
///
/// [serverKey] pins the ack to a specific connection; it defaults to the active
/// one. Pass it explicitly when the channel may live on a background server
/// (e.g. a voice call pinned to a server the user has since navigated away
/// from).
void markChannelRead(
  WidgetRef ref,
  String channelId, {
  String? serverKey,
  String? fallbackMessageId,
  bool releaseHold = false,
}) {
  final key = serverKey ?? ref.readActiveServerKey();
  if (key == null) return;
  final tracker = ref.read(readStateControllerProvider(key).notifier);
  // Reading an unopened channel's provider would build it just to fire (and
  // drop) a history fetch.
  final provider = accordMessagesControllerProvider(key, channelId);
  final messages = ref.exists(provider) ? ref.read(provider) : null;
  final candidates = <String>[
    if (messages?.isNotEmpty == true) messages!.last.id,
    if (fallbackMessageId != null) fallbackMessageId,
    if (tracker.latestMessageId(channelId) case final id?) id,
  ]..removeWhere((id) => id.isEmpty);
  if (candidates.isEmpty) {
    if (releaseHold) tracker.releaseHold(channelId);
    tracker.markRead(channelId);
    return;
  }
  candidates.sort(compareMessageIds);
  tracker.acknowledge(
    ref.read(accordAuthProvider.notifier).clientForKey(key),
    channelId,
    candidates.lastOrNull,
    releaseHold: releaseHold,
  );
}
