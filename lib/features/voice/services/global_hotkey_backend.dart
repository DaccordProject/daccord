import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend_stub.dart'
    if (dart.library.ffi) 'package:bonfire/features/voice/services/global_hotkey_backend_native.dart'
    as platform;
import 'package:flutter/foundation.dart';

export 'package:bonfire/features/voice/models/global_hotkey.dart';

/// Test seam for injecting a mock [GlobalHotkeyBackend] into [VoiceController]
/// and [VoiceSettingsScreen]. Reset to `null` in test `tearDown`.
@visibleForTesting
GlobalHotkeyBackend Function()? debugGlobalHotkeyBackendFactory;

/// Creates the platform's [GlobalHotkeyBackend] (Windows, macOS, Linux, or
/// no-op on Web/iOS/Android).
GlobalHotkeyBackend createGlobalHotkeyBackend() =>
    debugGlobalHotkeyBackendFactory?.call() ??
    platform.createPlatformGlobalHotkeyBackend();
