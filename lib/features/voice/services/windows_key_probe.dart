import 'package:bonfire/features/voice/services/windows_key_probe_stub.dart'
    if (dart.library.ffi) 'package:bonfire/features/voice/services/windows_key_probe_ffi.dart'
    as probe;

bool get windowsGlobalHotkeysSupported => probe.windowsGlobalHotkeysSupported;

bool isWindowsVirtualKeyDown(int virtualKey) =>
    probe.isWindowsVirtualKeyDown(virtualKey);

int? windowsVirtualKeyForHid(int usbHidUsage) =>
    probe.windowsVirtualKeyForHid(usbHidUsage);
