---
title: Keyboard Shortcuts
description: Keyboard shortcuts for faster navigation in daccord.
order: 2
section: troubleshooting
---

# Keyboard Shortcuts

Press **Ctrl+/** (**⌘+/** on macOS) anywhere on the home screen to see the
shortcuts in force. **Settings → Keybinds** lets you add your own: pick an
action, press **Record keybind**, then press the keys you want. A recorded
keybind wins over the built-in one when they clash; remove it with the × next
to it. Built-in keybinds can also be re-recorded, removed, or restored from
the same page.

## Navigation and voice

On macOS, **⌘** works in place of **Ctrl** (both are accepted) and **⌥**
corresponds to **Alt**.

| Shortcut | Action |
|----------|--------|
| Ctrl+K / ⌘+K | Find or jump to a channel (quick switcher) |
| Alt+↑ / Alt+↓ | Previous / next channel in the space |
| Ctrl+Alt+↑ / Ctrl+Alt+↓ | Previous / next space in the rail |
| Ctrl+Shift+M / ⌘+⇧+M | Mute or unmute your microphone |
| Ctrl+Shift+D / ⌘+⇧+D | Deafen or undeafen |
| Ctrl+U / ⌘+U | Show or hide the member list |
| Ctrl+, / ⌘+, | Open settings |
| Ctrl+/ / ⌘+/ | Show the shortcuts list |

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
