---
title: Moderation
description: Keep your community safe with moderation tools.
order: 2
section: administration
---

# Moderation

daccord provides tools for space admins and moderators to manage members and content.

## Member Actions

Right-click a member in the member list to access moderation actions:

- **Kick** -- Remove a member from the space. They can rejoin with a new invite.
- **Ban** -- Permanently remove a member and prevent them from rejoining.
- **Timeout** -- Temporarily restrict a member's ability to send messages.
- **Mute** -- Prevent a member from speaking in voice channels.
- **Deafen** -- Prevent a member from hearing audio in voice channels.

These actions require the appropriate permissions for your role.

A kicked or banned member's client drops the space as soon as the server tells
it, closing any of its open tabs — they can't keep browsing it, or start direct
messages with its members, from a stale view.

## Voice Moderation

Right-click (on desktop) or long-press (on touch devices) someone in a voice
channel or in-call participant tile to moderate them. You only see the actions
your roles and role hierarchy allow:

- **Server Mute** (Mute Members): prevents them from speaking across voice
  channels in the space until lifted.
- **Server Deafen** (Deafen Members): prevents them from hearing or speaking.
- **Move To** (Move Members): moves them to another voice channel. On desktop
  you can also drag a participant onto another voice channel.
- **Disconnect** (Move Members): removes them from voice.

The server enforces these controls in LiveKit. Server-muted and server-deafened
members show a red microphone or headset icon in the participant list.

A voice channel's **user limit** (configured under **Edit channel** with the
`manage_channels` permission) caps how many people can join (shown as `2/10`
beside the channel). Members with `move_members` can still join a full channel.

## Managing Bans

1. Open space settings.
2. Go to the **Bans** section.
3. View the list of banned users.
4. Select a user and click **Unban** to allow them to rejoin.

You can unban multiple users at once using bulk selection.

## Reports

Anyone can report a message or an account, and reports are what moderators
act on.

**Filing a report.** Open a message's actions menu (long-press on touch,
right-click or the "..." button on desktop) and choose **Report**, or use
**Report user** on a profile popout or in a direct message's user menu. Pick a
reason, add optional detail, and submit. Reporting is available everywhere
messages are -- inside a space and in direct messages alike.

A reported message is hidden from the reporter's own view straight away, on that
device, whatever the moderators later decide. The report dialog also offers to
**block** the account; outside a space that option is pre-selected, because a
direct message has no moderators and blocking is what actually stops the
contact.

**Where a report goes.** A report filed inside a space goes to that space's
moderators. A report filed outside a space goes to the server operator, on
servers that accept account-level reports; where a server does not, the dialog
says so rather than implying someone will review it, and the block and the local
hide still apply.

**Reviewing reports.** With the `ban_members` permission, open the reports panel
to see what has been filed. Each report can be dismissed, resolved, or actioned
by deleting the reported message, kicking, or banning the account -- resolving a
report from that panel performs the action and closes it in one step.

## Deleting Messages

Admins and moderators can delete any message in channels they have permission to moderate. Right-click the message and select **Delete**.

## Audit Log

The audit log records all administrative actions taken in your space:

1. Open space settings.
2. Go to **Audit Log**.
3. Browse actions by type (kicks, bans, channel changes, role changes, etc.).
4. Use the filter and search to find specific events.

Each entry shows who performed the action, what was affected, and when it happened.

## Device bans (server administrators)

Space bans stop an account. When someone keeps returning with fresh accounts,
a server (instance) administrator can ban their devices too:

1. Open **Server administration** (Settings → Account) and go to **Users**.
2. Open the account's **⋮** menu and choose **Ban devices…**. The entry is
   hidden for your own account, other administrators and bots.
3. Optionally give a reason. **Also disable this account** is checked by
   default: a device ban alone doesn't sign the account out or stop it, so
   leave it checked unless you only want to block new sign-ups.
4. Confirm with **Ban devices**.

This bans every device the account has signed in from on this server. A banned
device can't register a new account or sign in to any account on the server,
and a session already open on it is ended the next time it connects. If the
snackbar says no devices were recorded, the account has only used older apps
since the server started recording devices; disabling the account still
applies.

The **Devices** tab lists every device ban, newest first, with the account it
came from, a shortened device fingerprint, the reason, when it was made and by
whom. **Unban** lifts one; it does not re-enable a disabled account (do that
from **Users**).

Device bans raise the cost of ban evasion; they are not airtight:

- A modified client can simply not send a fingerprint, and servers accept
  sign-ins without one so that older apps keep working.
- The web app has no hardware identifier, so it uses a random ID kept in the
  browser's site storage. Clearing site data or using another browser profile
  produces a new device.
- Each server sees a different fingerprint for the same device, so a ban never
  carries over to another server. See
  [Network Behavior and Privacy](../privacy-network.md#device-fingerprint) for
  how fingerprints are derived.
