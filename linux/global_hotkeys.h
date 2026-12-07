#ifndef RUNNER_GLOBAL_HOTKEYS_H_
#define RUNNER_GLOBAL_HOTKEYS_H_

#include <flutter_linux/flutter_linux.h>

// Registers the `com.daccord.app/global_hotkeys` method channel on |view|'s
// engine, backing it with X11 `XQueryKeymap` polling (via dynamically loaded
// libX11) on X11 sessions and the `org.freedesktop.portal.GlobalShortcuts` XDG
// Desktop Portal on Wayland sessions.
//
// Call once after the FlView is created; call `global_hotkeys_shutdown()` on
// application shutdown to stop timers/sessions cleanly.
void global_hotkeys_register(FlView* view);

// Stops any active global hotkey watcher or portal session.
void global_hotkeys_shutdown();

#endif  // RUNNER_GLOBAL_HOTKEYS_H_
