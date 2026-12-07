import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/shared/utils/external_url.dart';

/// Join messages may contain an outdated name (including a legacy email
/// username). Resolve their text from the same current name as the header,
/// including the safe "Unknown" fallback while the author is loading.
String accordMessageText(AccordMessage message, {required String authorName}) {
  if (message.type == 'member_join') {
    return '$authorName joined the server.';
  }
  return message.content;
}

/// Resolves a message's author display name: a per-message webhook override
/// (`webhook_author.name`) wins over the space member nickname, global user
/// display name/username, and [fallback].
String accordMessageAuthorName(
  AccordMessage message, {
  AccordMember? member,
  AccordUser? user,
  void Function(String userId)? ensure,
  String fallback = 'Unknown',
}) {
  final webhookName = message.webhookAuthorName?.trim();
  if (webhookName != null && webhookName.isNotEmpty) return webhookName;
  return accordAuthorNameOf(
    message.authorId,
    member: member,
    user: user,
    ensure: ensure,
    fallback: fallback,
  );
}

/// Resolves a message's author avatar URL. If the webhook message carries a
/// per-message avatar (`webhook_author.avatar`), it is honoured only when
/// [classifyMessageMediaUrl] classifies it as a trusted first-party CDN URL
/// (never triggering unconsented external/SSRF fetches). Otherwise falls back
/// to the author's member/user avatar URL.
String? accordMessageAuthorAvatarUrl(
  AccordMessage message, {
  AccordMember? member,
  AccordUser? user,
  String? cdnUrl,
}) {
  final override = message.webhookAuthorAvatar?.trim();
  if (override != null && override.isNotEmpty) {
    final decision = classifyMessageMediaUrl(override, trustedBaseUrl: cdnUrl);
    if (decision.disposition == MessageMediaUrlDisposition.trusted &&
        decision.uri != null) {
      return decision.uri.toString();
    }
  }
  return accordAuthorAvatarUrlOf(member: member, user: user, cdnUrl: cdnUrl);
}

/// Whether [message] should show the "APP" badge — true for any webhook
/// message or any message authored by a bot account.
bool accordMessageHasAppBadge(
  AccordMessage message, {
  AccordMember? member,
  AccordUser? user,
}) =>
    (message.webhookId != null && message.webhookId!.isNotEmpty) ||
    (member?.user?.bot ?? user?.bot ?? false);

