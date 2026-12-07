/// Forwarding re-posts a message elsewhere as a quoted snapshot under a
/// "Forwarded" line, after the sender's optional comment. It is plain message
/// text (plus re-uploaded files), so every client and server can show it.
///
/// Destination filtering enforces channel send permissions (read-only,
/// archived, hidden, and non-text channels are excluded) and E2EE/private-chat
/// boundaries (encrypted/private messages are never offered plaintext space
/// channels, and undecryptable ciphertext is never forwarded).
library;

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/permissions.dart';

/// The server's message length limit.
const int maxForwardedMessageLength = 4000;

/// A single destination offered in the Forward Message picker.
class ForwardDestination {
  const ForwardDestination({
    required this.channelId,
    required this.label,
    required this.isPrivate,
    this.isAnnouncement = false,
  });

  final String channelId;
  final String label;

  /// True for DM / group-DM channels (subject to E2EE private-chat rules).
  final bool isPrivate;

  /// True for space announcement channels.
  final bool isAnnouncement;
}

/// The text of a forwarded message.
///
/// [sourceLabel] names where it came from (`#general`, `a direct message`),
/// [link] jumps back to the original when the reader can open it. The quoted
/// original (and if necessary the comment) is shortened with an ellipsis so
/// the whole stays within [maxLength].
String forwardedMessageContent({
  required String original,
  required String authorName,
  required String sourceLabel,
  String? link,
  String comment = '',
  int maxLength = maxForwardedMessageLength,
}) {
  final safeSource = _singleLine(sourceLabel);
  final safeAuthor = _singleLine(authorName);
  final header = StringBuffer('-# ↪ Forwarded from $safeSource · $safeAuthor');
  if (link != null && link.isNotEmpty) {
    header.write(' · [Jump to original]($link)');
  }
  final headerText = header.toString();

  final note = comment.trim();
  var prefix = note.isEmpty ? '' : '$note\n\n';
  if (prefix.length + headerText.length > maxLength) {
    final prefixBudget = maxLength - headerText.length - 3; // '…\n\n'
    if (prefixBudget <= 0) {
      return headerText.length <= maxLength
          ? headerText
          : '${headerText.substring(0, maxLength - 1).trimRight()}…';
    }
    prefix = '${note.substring(0, prefixBudget).trimRight()}…\n\n';
  }

  final body = original.trim();
  if (body.isEmpty) return '$prefix$headerText';

  var quote = body.split('\n').map((line) => '> $line').join('\n');
  final budget = maxLength - prefix.length - headerText.length - 1;
  if (budget <= 3) return '$prefix$headerText';
  if (quote.length > budget) {
    quote = '${quote.substring(0, budget - 1).trimRight()}…';
  }
  return '$prefix$headerText\n$quote';
}

String _singleLine(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

/// Whether [message] can be forwarded at all.
///
/// Guests are read-only and cannot send messages anywhere. Undecryptable or
/// unverified E2EE messages (`encryptionError != null` or raw `daccord-e2ee:`
/// ciphertext) must never be forwarded.
bool isMessageForwardable(AccordMessage message, {bool isGuest = false}) {
  if (isGuest) return false;
  if (message.encryptionError != null) return false;
  if (message.content.startsWith('daccord-e2ee:')) return false;
  return true;
}

/// Whether [message] originates from an E2EE or private chat (a DM/group DM or
/// an encrypted message) and must therefore never be forwarded into a plaintext
/// space channel.
bool isEncryptedOrPrivateSource({
  required AccordMessage message,
  required String? sourceSpaceId,
}) => message.isEncrypted || sourceSpaceId == null;

/// Whether [message] has no text body and every attachment is E2EE-encrypted
/// (meaning nothing from the original message itself can be forwarded).
bool hasOnlyEncryptedAttachments(
  AccordMessage message, {
  String? resolvedText,
}) {
  final body = (resolvedText ?? message.content).trim();
  return body.isEmpty &&
      message.attachments.isNotEmpty &&
      message.attachments.every((a) => a.encryption != null);
}

/// User-facing reason private-chat (DM) forwarding is currently blocked on this
/// device, or `null` when sending to encrypted private chats is allowed.
String? privateChatForwardBlocker({
  PrivateChatEncryption? encryption,
  PrivateChatSetup? setup,
}) {
  if (encryption == null) return null;
  final effective = setup ?? encryption.setup;
  return switch (effective) {
    PrivateChatSetup.blocked => encryption.blockedReason,
    PrivateChatSetup.pending ||
    PrivateChatSetup.approved => PrivateChatEncryption.pendingMessage,
    PrivateChatSetup.active || PrivateChatSetup.unknown => null,
  };
}

/// Whether [channel] is marked archived (read-only).
bool isArchivedChannel(AccordChannel channel) {
  final value = channel.archived;
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final lower = value.trim().toLowerCase();
    return lower == 'true' || lower == '1';
  }
  return false;
}

/// Whether the current user can forward a message into space [channel].
///
/// Enforces:
/// - non-guest session;
/// - text-like channel (`text` or `announcement`), not archived;
/// - effective channel permissions grant `send_messages`;
/// - when `view_channel` is modeled in [spacePermissions] or the channel's
///   permission overwrites, effective channel permissions retain `view_channel`.
bool canForwardToSpaceChannel({
  required AccordChannel channel,
  required Set<String> spacePermissions,
  required String everyoneRoleId,
  required Set<String> memberRoleIds,
  required String currentUserId,
  bool isGuest = false,
}) {
  if (isGuest) return false;
  if (channel.type != 'text' && channel.type != 'announcement') return false;
  if (isArchivedChannel(channel)) return false;

  final effective = accordEffectiveChannelPermissions(
    permissions: spacePermissions,
    channel: channel,
    everyoneRoleId: everyoneRoleId,
    memberRoleIds: memberRoleIds,
    currentUserId: currentUserId,
  );
  if (!accordHasPermission(effective, AccordPermission.sendMessages)) {
    return false;
  }

  final tracksViewChannel =
      spacePermissions.contains(AccordPermission.viewChannel) ||
      channel.permissionOverwrites.any(
        (overwrite) =>
            overwrite.deny.any(
              (perm) => perm.toString() == AccordPermission.viewChannel,
            ) ||
            overwrite.allow.any(
              (perm) => perm.toString() == AccordPermission.viewChannel,
            ),
      );
  if (tracksViewChannel &&
      !accordHasPermission(effective, AccordPermission.viewChannel)) {
    return false;
  }

  return true;
}

/// Builds the allowed forward destinations for [message], enforcing both space
/// channel permissions and E2EE/private-chat boundaries.
List<ForwardDestination> buildForwardDestinations({
  required AccordMessage message,
  required String? sourceSpaceId,
  required List<AccordChannel> spaceChannels,
  required List<AccordChannel> dmChannels,
  required Set<String> spacePermissions,
  required String everyoneRoleId,
  required Set<String> memberRoleIds,
  required String currentUserId,
  required String Function(AccordChannel dm) dmLabel,
  bool isGuest = false,
  bool privateChatBlocked = false,
}) {
  if (isGuest || !isMessageForwardable(message, isGuest: isGuest)) {
    return const [];
  }
  final privateOnly = isEncryptedOrPrivateSource(
    message: message,
    sourceSpaceId: sourceSpaceId,
  );
  final destinations = <ForwardDestination>[];
  if (!privateOnly) {
    for (final channel in spaceChannels) {
      if (canForwardToSpaceChannel(
        channel: channel,
        spacePermissions: spacePermissions,
        everyoneRoleId: everyoneRoleId,
        memberRoleIds: memberRoleIds,
        currentUserId: currentUserId,
        isGuest: isGuest,
      )) {
        destinations.add(
          ForwardDestination(
            channelId: channel.id,
            label: '#${channel.name ?? channel.id}',
            isPrivate: false,
            isAnnouncement: channel.type == 'announcement',
          ),
        );
      }
    }
  }
  if (!privateChatBlocked) {
    for (final dm in dmChannels) {
      if (dm.type != 'dm' && dm.type != 'group_dm') continue;
      if (isArchivedChannel(dm)) continue;
      destinations.add(
        ForwardDestination(
          channelId: dm.id,
          label: dmLabel(dm),
          isPrivate: true,
        ),
      );
    }
  }
  return destinations;
}
