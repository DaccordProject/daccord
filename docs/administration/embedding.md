---
title: Embedding a Space on Your Website
description: Put a chat room for your space on any website, including static sites such as GitHub Pages.
order: 5
section: administration
---

# Embedding a Space on Your Website

You can put a chat room for your space on any web page, including static sites like GitHub Pages, by embedding the web client at `https://daccord.gg/chat/` in an `<iframe>`. Visitors sign in or create an account inside the frame and land straight in your space.

## The Snippet

```html
<iframe
  src="https://daccord.gg/chat/?connect=chat.example.org/my-space&channel=general"
  title="Chat"
  style="width: 100%; height: 600px; border: 0;"
  allow="microphone; camera; display-capture; clipboard-write; autoplay; fullscreen">
</iframe>
```

Replace `chat.example.org` with your server's address and `my-space` with your space's slug (or ID).

The `allow` list lets visitors use voice, video and screen sharing from inside the frame. Leave out what you don't want; browsers block those features in a frame unless the page grants them.

## URL Parameters

| Parameter | Example | Meaning |
|-----------|---------|---------|
| `connect` | `chat.example.org/my-space` | Required. Your server's `host[:port]`, optionally followed by `/` and the space slug or ID. The same payload as a `daccord://connect/...` link. |
| `channel` | `general` | Optional. The channel to open, by name. Ignored if more than one channel has that name. |
| `invite` | `a1b2c3` | Optional. An invite code, for spaces that aren't public. |
| `embed` | `1` | Optional. Shows the embedded layout in a normal browser tab, which is handy for previewing your link. Framed pages always use it. |

Sign-in tokens are never accepted in the URL: a page URL is visible to the site that embeds it.

## What Visitors See

Inside a frame the client runs in **embed mode**: a single space with its channel list, messages and member list. The space list, direct messages, server discovery and account switching are hidden. Status, settings and sign-out stay available. The first-run tour and "What's new" dialogs are skipped.

A visitor who isn't signed in sees the sign-in form, already pointed at your server, and can create an account there. After signing in, they join the space and the channel opens.

## Setting Up Your Server

- **Let visitors join.** Turn on **Public space** in Space settings, or put an `invite` code in the URL. Use an invite that doesn't expire if the page should keep working.
- **Allow the web client's origin.** If your server sets `CORS_ALLOWED_ORIGINS`, add `https://daccord.gg` to it. The client runs on daccord.gg, not on your page's own address. Servers that don't set it allow every origin.

## Limitations

- **Visitors sign in inside the frame.** Browsers keep an embedded site's storage separate from the same site opened directly, so being signed in at daccord.gg doesn't carry over into your page, and the other way round. Sessions persist between visits to your page.
- **Reading without an account isn't available yet.** Anonymous, read-only guest access is planned but not enabled in the client.
- **Strict browser privacy settings** that block all third-party storage (some Safari and Brave configurations) can stop the frame from remembering the sign-in between visits.
