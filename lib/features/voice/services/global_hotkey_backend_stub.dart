import 'package:bonfire/features/voice/models/global_hotkey.dart';

/// Web has no OS-level global hotkey APIs; voice hotkeys stay focus-only.
GlobalHotkeyBackend createPlatformGlobalHotkeyBackend() =>
    NoopGlobalHotkeyBackend(
      detail: 'Global hotkeys are only available in the desktop app.',
    );
