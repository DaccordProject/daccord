import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/messaging/utils/emoji_catalog.dart';
import 'package:bonfire/shared/utils/external_url.dart';

/// Whether [message] is a pin system notification (`type == 'pin'` from
/// `accordserver#122`, or legacy `'channel_pinned_message'`).
bool isPinMessage(AccordMessage message) =>
    message.type == 'pin' || message.type == 'channel_pinned_message';

/// Whether [message] is one the server wrote about an action (a member
/// joining, a pin) rather than something a person typed. Rendered as plain
/// text with the author's current name, never as Markdown.
bool isSystemMessage(AccordMessage message) =>
    message.type == 'member_join' || isPinMessage(message);

/// System messages may contain an outdated name (including a legacy email
/// username) or an empty body. Resolve their text from the same current name
/// as the header, including the safe "Unknown" fallback while the author is
/// loading.
String accordMessageText(AccordMessage message, {required String authorName}) {
  if (message.type == 'member_join') {
    return '$authorName joined the server.';
  }
  if (isPinMessage(message)) {
    return '$authorName pinned a message to this channel.';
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

/// Flattens [content] to a single plain-text line suitable for previews (such
/// as the delete confirmation dialog): drops Markdown syntax, replaces
/// `:shortcode:` tokens with Unicode glyphs, masks spoilers, and collapses
/// whitespace.
String plainMessagePreview(String content) {
  var text = content
      // Fenced code: keep the code, drop the fences and language tag.
      .replaceAllMapped(
        RegExp(r'```[a-zA-Z0-9_+-]*\n?([\s\S]*?)```'),
        (m) => m[1]!,
      )
      // Masked links [label](url) → label.
      .replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\((https?://[^)]+)\)'),
        (m) => m[1]!,
      )
      // Line prefixes: headings, subtext, quotes.
      .replaceAll(RegExp(r'^(#{1,3}|-#|>{1,3})\s+', multiLine: true), '')
      // Spoilers stay hidden in previews too.
      .replaceAll(RegExp(r'\|\|[\s\S]+?\|\|'), '(spoiler)')
      // Inline markers.
      .replaceAllMapped(
        RegExp(r'(\*\*\*|\*\*|__|~~|\*|_|`)(.+?)\1'),
        (m) => m[2]!,
      );
  text = text.replaceAllMapped(RegExp(r':([a-z0-9_+-]+):'), (m) {
    final glyph = resolveEmojiGlyph(m[0]!);
    return glyph == m[0] || glyph.isEmpty ? m[0]! : glyph;
  });
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}
