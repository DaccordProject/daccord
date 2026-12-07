#ifndef RUNNER_TRAY_HOST_H_
#define RUNNER_TRAY_HOST_H_

#include <flutter_linux/flutter_linux.h>

// Registers the `com.daccord.app/desktop_tray` method channel on |view|'s
// engine so Dart can check whether the Linux desktop environment exposes a
// StatusNotifierItem system tray host before enabling close-to-tray.
//
// Call once, after the FlView is created. The channel object is owned by the
// process and lives until exit.
void tray_host_register(FlView* view);

#endif  // RUNNER_TRAY_HOST_H_
