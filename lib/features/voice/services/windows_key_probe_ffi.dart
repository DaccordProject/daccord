import 'dart:ffi' as ffi;
import 'dart:io' show Platform;

import 'package:bonfire/features/voice/utils/hotkey_keycode_map.dart';

typedef _GetAsyncKeyStateNative = ffi.Int16 Function(ffi.Int32 vKey);
typedef _GetAsyncKeyStateDart = int Function(int vKey);

typedef _MapVirtualKeyWNative =
    ffi.Uint32 Function(ffi.Uint32 uCode, ffi.Uint32 uMapType);
typedef _MapVirtualKeyWDart = int Function(int uCode, int uMapType);

/// `MAPVK_VSC_TO_VK_EX`: translates a Windows scan code (including `0xE0xx`
/// extended keys) into a virtual key code that distinguishes left/right
/// modifiers.
const int _mapVkVscToVkEx = 3;

/// Windows allows any desktop process to query physical key state with
/// `GetAsyncKeyState`, focused or not, with no extra OS permissions.
/// Disabled under `flutter test` where there is no interactive keyboard.
final bool windowsGlobalHotkeysSupported =
    Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');

_GetAsyncKeyStateDart? _getAsyncKeyState;
_MapVirtualKeyWDart? _mapVirtualKeyW;
bool _loadAttempted = false;

void _ensureLoaded() {
  if (_loadAttempted || !windowsGlobalHotkeysSupported) return;
  _loadAttempted = true;
  try {
    final user32 = ffi.DynamicLibrary.open('user32.dll');
    _getAsyncKeyState = user32
        .lookupFunction<_GetAsyncKeyStateNative, _GetAsyncKeyStateDart>(
          'GetAsyncKeyState',
        );
    _mapVirtualKeyW = user32
        .lookupFunction<_MapVirtualKeyWNative, _MapVirtualKeyWDart>(
          'MapVirtualKeyW',
        );
  } catch (_) {
    _getAsyncKeyState = null;
    _mapVirtualKeyW = null;
  }
}

/// Whether Windows virtual key [virtualKey] is currently held down.
bool isWindowsVirtualKeyDown(int virtualKey) {
  _ensureLoaded();
  final fn = _getAsyncKeyState;
  if (fn == null) return false;
  return (fn(virtualKey) & 0x8000) != 0;
}

/// Translates a USB HID usage code into its Windows virtual key code via
/// Flutter's scan-code map and `MapVirtualKeyW(MAPVK_VSC_TO_VK_EX)`.
int? windowsVirtualKeyForHid(int usbHidUsage) {
  if (!windowsGlobalHotkeysSupported) return null;
  final scanCode = windowsScanCodeForHid(usbHidUsage);
  if (scanCode == null) return null;
  _ensureLoaded();
  final fn = _mapVirtualKeyW;
  if (fn == null) return null;
  final vk = fn(scanCode, _mapVkVscToVkEx);
  return vk == 0 ? null : vk;
}
