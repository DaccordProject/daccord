---
title: Keyboard Shortcuts
description: Keyboard shortcuts for faster navigation in daccord.
order: 2
section: troubleshooting
---

# Keyboard Shortcuts

## Messaging

| Shortcut | Action |
|----------|--------|
| Enter | Send message |
| Shift+Enter | New line in message (desktop and web) |
| ↑ (empty composer) | Edit your last message in the channel |
| Escape | Cancel a reply, or close the @mention list |
| Tab / Enter (with the @mention list open) | Insert the highlighted mention; ↑/↓ move the highlight |
| Ctrl+V / Cmd+V | Paste image or text from clipboard |

## Editing a Message

| Shortcut | Action |
|----------|--------|
| Enter | Save the edited message |
| Shift+Enter | New line |
| Escape | Cancel the edit |

The visible **Cancel** button discards an edit too. To start editing, press ↑ in
the empty composer, or open the message's context menu and choose **Edit**.

## Voice Hotkeys

Configure Push-to-Talk, Toggle Mute, and Toggle Deafen in **Settings → Voice & Video → Input mode & hotkeys**.

| Default Shortcut | Action |
|------------------|--------|
| `` ` `` (hold, when Push-to-Talk is on) | Push-to-Talk |
| Ctrl+Shift+M / ⌘⇧M | Toggle Mute |
| Ctrl+Shift+D / ⌘⇧D | Toggle Deafen |

### Global (Background) Voice Hotkeys

During an active voice call, Daccord activates system-wide hotkeys on desktop so Push-to-Talk, Mute, and Deafen keep working while another application (game, browser, IDE) has keyboard focus:

- **Windows:** Works out of the box with no additional permissions.
- **macOS:** Requires **Input Monitoring** permission (*System Settings → Privacy & Security → Input Monitoring*). Until granted, Daccord shows a status banner with a direct link to Input Monitoring settings and falls back to focus-only shortcuts.
- **Linux (X11):** Works out of the box on X11 sessions.
- **Linux (Wayland):** Uses the standard `org.freedesktop.portal.GlobalShortcuts` XDG Desktop Portal (supported by KDE Plasma, Hyprland, GNOME 48+, etc.). On Wayland compositors without GlobalShortcuts portal support, Daccord displays a status notice and falls back to focus-only shortcuts.
- **Web:** Focus-only shortcuts (browsers cannot monitor keys outside the active tab).

Global hotkey watchers only run while connected to a voice channel and are stopped immediately when you leave the call.

## Mobile / Touch

On Android and other touch devices, long-press a message to open the context menu (reply, edit, delete, react).
