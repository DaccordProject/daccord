---
title: Managing Your Space
description: Configure channels, roles, and settings for your space.
order: 1
section: administration
---

# Managing Your Space

If you own a space, or have a role with **Manage Space**, you can manage its channels, roles, and settings. Not sure you have access, or want a space of your own? See [Becoming an Admin](becoming-an-admin.md).

## Accessing Space Settings

Right-click a space icon in the space bar and select **Space Settings** (or the equivalent admin option) to open the management panel.

## Icon and Banner

Upload an icon in **Overview**, apply the crop, then choose **Save settings**.
The pending preview shows the selected crop immediately. Icons are exported as
PNG up to 512 pixels; banners use a 16:9 crop up to 1024 pixels wide. Banner
changes and removal save immediately, with **Save settings** available to retry
an unsuccessful change. Saved replacements refresh the settings preview and
space bar during the same session, even when the server reuses the image URL.

## Channels

### Creating a Channel

1. In space settings, go to the Channels section.
2. Click **Create Channel**.
3. Choose a channel type (text, voice, announcement, or forum).
4. Enter a name and optionally assign it to a category.
5. Click **Create**.

### Editing a Channel

Click on a channel in the settings list to edit its name, topic, or other properties.

### Deleting a Channel

Select a channel and click **Delete**. This permanently removes the channel and all its messages.

### Categories

Channels can be organized into categories. Create, rename, or delete categories from the Channels section.

## Roles

Roles control what members can do in your space.

### Creating a Role

1. Go to the Roles section in space settings.
2. Click **Create Role**.
3. Set a name and color.
4. Toggle individual permissions on or off.
5. Save the role.

### Assigning Roles

Right-click a member in the member list and select a role to assign or remove.

### Channel Permissions

You can set per-channel permission overrides for specific roles:

1. Open the channel's settings.
2. Go to Permissions.
3. Add a role and set permissions to **Allow**, **Inherit**, or **Deny** for each permission.

## Welcome Screen

Open **Welcome screen** in space settings (needs Manage Space) to greet members
the first time they open the space. Write a short description and recommend up
to five channels, each with an emoji and a reason to go there. Turn on **Show
to new members** to enable it. Each member sees it once per space; tapping a
recommended channel opens it.

## Invites

See [Invites](invites.md) for details on inviting people to your server.

## Arcade

Open **Arcade** in space settings to enable reviewed games and manage the
space's Arcade. See [Managing Arcade](managing-arcade.md) for channel placement,
notifications, idle cleanup, and custom extensions.

## Webhooks

A webhook lets another service post into a text or announcement channel —
monitoring alerts, download notifications, or CI results. In **Space Settings →
Webhooks** (requires the **Manage Webhooks** permission):

1. Click **New webhook**, give it a name, and pick the channel it posts in.
2. Webhook URLs are masked by default. Confirm to reveal or copy the secret URL,
   then paste it into the service's notification settings.
3. From the **⋮** menu you can rename the webhook, move it to another channel,
   change or remove its avatar, or delete it.

Keep webhook URLs secret: anyone who has the URL can post in that channel.
Deleting a webhook immediately stops its URL from working while keeping messages
it already posted. Messages from webhooks and bot accounts show an **APP** badge
next to the author name.

## Events

Plan things for the space — a movie night in a voice or stage channel, or a
meetup somewhere else. The **Events** row at the top of the channel list shows
how many are coming up, and turns red with **LIVE** while one is under way.

- **Create event** (needs **Manage Events** or **Manage Space**): pick a voice
  or stage channel or type an external location, a name, a description, when it
  starts and (required for an external event) when it ends, and optionally a
  cover image.
- Anyone can click **Interested** — on desktop and mobile apps you receive a
  notification when it starts. **Add to calendar** exports a `.ics` file for
  your calendar app across desktop, mobile, and web.
- Events start automatically at their start time and end at their end time (or
  12 hours later if open-ended). Managers can also **Start now**, **End event**,
  **Edit**, **Cancel event**, or **Delete** from the event's menu.
- While a voice or stage event is live, **Join** puts you directly into its
  channel.
