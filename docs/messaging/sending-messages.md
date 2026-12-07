---
title: Sending Messages
description: Send, reply to, edit, and delete messages.
order: 1
section: messaging
---

# Sending Messages

## Sending

Type your message in the composer at the bottom of the message area and press **Enter** to send. In the desktop apps (Windows, macOS and Linux), press **Shift+Enter** to insert a new line without sending. On mobile, the keyboard's **Send** key sends the message.

daccord supports basic Markdown formatting in messages:

- `**bold**` for **bold**
- `*italic*` for *italic*
- `` `code` `` for `inline code`
- ``` ```code block``` ``` for code blocks

Server join messages show the member's current nickname, display name or
username, matching the author above the message. Older join messages also
follow name changes in chat, threads, pins, search results, reply previews and
copied text.

## Replying

To reply to a specific message:

1. Hover over the message and click the **Reply** button in the floating action bar, or right-click and select **Reply**.
2. A reply bar appears above the composer showing "Replying to [name]".
3. Type your reply and send as usual.
4. Click the **x** on the reply bar to cancel.

## Editing

You can edit your own messages:

1. Hover over your message and click the **Edit** button, or right-click and select **Edit**.
2. The message text becomes editable inline.
3. Press **Enter** to save your changes.
4. Press **Escape** to cancel and discard changes.

You can also press the **Up arrow** key in an empty composer to quickly edit your last sent message.

Edited messages display an "(edited)" indicator.

## Deleting

To delete your own message:

1. Hover over the message and click the **Delete** button, or right-click and select **Delete**.
2. Confirm the deletion.

Admins may also be able to delete other users' messages depending on their permissions.

## Drafts

If you switch to a different channel before sending, your unfinished message is automatically saved as a draft. When you return to that channel, the draft is restored so you can continue where you left off.

## Sending While Disconnected

If you lose your connection, you can still type and send messages. They are queued locally and sent automatically once the connection is restored. A "Message queued" notice appears below the composer to let you know.

## Typing Indicator

When you're typing, other users in the channel see a typing indicator below the message list showing your name.

On Web, keyboard and browser-menu text paste use the browser's normal editor
input. Native clients also support clipboard images and the large-text attachment
prompt.

## Link previews

**Show embeds and link previews** in appearance settings controls previews only
for your account; hiding them leaves the message text and attachments visible.
YouTube previews retain the title, 16:9 poster and **Open in YouTube** link. Web
can load the official player after you select **Play · load from YouTube**;
native clients and narrow message columns use the external link. Playback stops
when its message leaves view, the channel changes or the app loses focus. A
player error returns to the poster with the external link.

External posters require the existing media consent. Starting the player also
contacts YouTube's official player/API hosts; no player is loaded merely by
opening message history. Player behavior follows the
[YouTube IFrame API](https://developers.google.com/youtube/iframe_api_reference).

Author/moderator suppression, angle-bracket link exclusion and asynchronous
unfurl permission/federation behavior still require server support (#352).
The client respects a suppression flag when supplied by the server.

## Formatting

Messages use Markdown — `**bold**`, `*italic*`, `~~strike~~`, `` `code` ``,
fenced code blocks, `> quotes`, lists and `# headings` — plus a few chat
extras:

| Type | Shows as |
|---|---|
| `__text__` | underlined |
| `\|\|text\|\|` | a spoiler, revealed on click |
| `-# text` (at the start of a line) | small, dimmed subtext |
| `<t:1792660000>` | a date and time in each reader's own time zone |
| `<t:1792660000:R>` | a live relative time ("in 3 hours", "2 days ago") |

Timestamp styles: `t` short time, `T` time with seconds, `d` short date, `D`
date, `f` date and time (the default), `F` with the weekday, `R` relative. The
number is a Unix time in seconds; hovering a timestamp shows the full date.

## Forwarding and Message Links

- **Forward** (message menu) posts a quoted copy of a message to another space
  channel where you have permission to send messages, or to a direct message,
  optionally preceded by your own comment. Read-only, archived, and hidden
  channels are excluded. Messages from end-to-end encrypted private chats can
  only be forwarded to other encrypted private chats (never to plaintext space
  channels), and encrypted attachments are never re-uploaded. Undecryptable
  messages and guest sessions cannot forward.
- **Copy message link** (space messages) copies a `daccord://navigate/…` link.
  Pasted in a message, `daccord://navigate/…` message and channel links become
  clickable and open the destination inside the app on desktop, mobile, and
  web.

## Mark Unread

**Mark unread** (message menu) makes that message and everything after it unread
again — on this device, on the server and on your other devices. While you stay
in the channel it stays unread; it is read again the next time you open it.
