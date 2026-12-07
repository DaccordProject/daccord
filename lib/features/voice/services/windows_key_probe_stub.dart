/// Stub Win32 key probe for non-FFI platforms (Web).
const bool windowsGlobalHotkeysSupported = false;

bool isWindowsVirtualKeyDown(int virtualKey) => false;

int? windowsVirtualKeyForHid(int usbHidUsage) => null;
