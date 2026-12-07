import 'package:accordkit/accordkit.dart';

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
