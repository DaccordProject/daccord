import 'dart:io' show Platform;

import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend_channel.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend_windows.dart';

/// Instantiates the appropriate [GlobalHotkeyBackend] for the host OS.
///
/// Under `flutter test`, returns [NoopGlobalHotkeyBackend] so tests never touch
/// real OS keyboard APIs unless explicitly injecting a fake backend.
GlobalHotkeyBackend createPlatformGlobalHotkeyBackend() {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return NoopGlobalHotkeyBackend();
  }
  if (Platform.isWindows) return WindowsGlobalHotkeyBackend();
  if (Platform.isMacOS) return MacOsGlobalHotkeyBackend();
  if (Platform.isLinux) return LinuxGlobalHotkeyBackend();
  return NoopGlobalHotkeyBackend(
    detail: 'Desktop global hotkeys are not used on mobile devices.',
  );
}
