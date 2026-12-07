import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:flutter/services.dart';

/// Default Push-to-Talk key: the key left of "1" (` on QWERTY, ² on AZERTY),
/// stored as a physical USB HID usage (`PhysicalKeyboardKey.backquote`).
const int kDefaultPushToTalkKey = 0x00070035;
const String kDefaultPushToTalkKeyLabel = '`';

/// Default Toggle Mute hotkey (`Ctrl+Shift+M` on Windows/Linux, `⌘⇧M` on
/// macOS).
GlobalHotkeyChord defaultMuteHotkey({bool macOS = false}) => GlobalHotkeyChord(
  usbHidUsage: PhysicalKeyboardKey.keyM.usbHidUsage,
  control: !macOS,
  shift: true,
  meta: macOS,
  label: GlobalHotkeyChord.formatLabel(
    keyLabel: 'M',
    control: !macOS,
    shift: true,
    meta: macOS,
    macOS: macOS,
  ),
);

/// Default Toggle Deafen hotkey (`Ctrl+Shift+D` on Windows/Linux, `⌘⇧D` on
/// macOS).
GlobalHotkeyChord defaultDeafenHotkey({bool macOS = false}) =>
    GlobalHotkeyChord(
      usbHidUsage: PhysicalKeyboardKey.keyD.usbHidUsage,
      control: !macOS,
      shift: true,
      meta: macOS,
      label: GlobalHotkeyChord.formatLabel(
        keyLabel: 'D',
        control: !macOS,
        shift: true,
        meta: macOS,
        macOS: macOS,
      ),
    );

/// Cached reverse lookup tables from USB HID usage → native physical keycode,
/// derived from Flutter's own keyboard maps so global bindings stay 100%
/// consistent with Flutter's [PhysicalKeyboardKey] events.
final Map<int, int> _hidToWindowsScanCode = _invertPhysicalMap(
  kWindowsToPhysicalKey,
);
final Map<int, int> _hidToMacOsKeyCode = _invertPhysicalMap(
  kMacOsToPhysicalKey,
);
final Map<int, int> _hidToLinuxX11KeyCode = _invertPhysicalMap(
  kLinuxToPhysicalKey,
);

Map<int, int> _invertPhysicalMap(Map<int, PhysicalKeyboardKey> source) {
  final map = <int, int>{};
  for (final entry in source.entries) {
    map.putIfAbsent(entry.value.usbHidUsage, () => entry.key);
  }
  return map;
}

/// Returns the Windows scan code (with `0xE0xx` prefix for extended keys) for
/// [usbHidUsage], or null if unmapped.
int? windowsScanCodeForHid(int usbHidUsage) =>
    _hidToWindowsScanCode[usbHidUsage];

/// Returns the macOS Carbon/CGKeyCode virtual keycode (`0x00..0x7E`) for
/// [usbHidUsage], or null if unmapped.
int? macOsKeyCodeForHid(int usbHidUsage) => _hidToMacOsKeyCode[usbHidUsage];

/// Returns the Linux XKB/X11 keycode (evdev + 8, `8..255`) for [usbHidUsage],
/// or null if unmapped.
int? linuxX11KeyCodeForHid(int usbHidUsage) =>
    _hidToLinuxX11KeyCode[usbHidUsage];

/// Whether [key] is one of the left/right modifier keys (Control, Shift, Alt,
/// Meta/Command/Super).
bool isModifierPhysicalKey(PhysicalKeyboardKey key) =>
    key == PhysicalKeyboardKey.controlLeft ||
    key == PhysicalKeyboardKey.controlRight ||
    key == PhysicalKeyboardKey.shiftLeft ||
    key == PhysicalKeyboardKey.shiftRight ||
    key == PhysicalKeyboardKey.altLeft ||
    key == PhysicalKeyboardKey.altRight ||
    key == PhysicalKeyboardKey.metaLeft ||
    key == PhysicalKeyboardKey.metaRight;

/// Maps a USB HID usage code (Keyboard/Keypad page `0x00070000`) to its XKB
/// keysym name for the XDG Desktop Portal `GlobalShortcuts` `preferred_trigger`
/// specification, or null if no portable keysym name exists.
String? xdgKeysymForHid(int usbHidUsage) {
  const page = 0x00070000;
  final usage = usbHidUsage - page;
  if (usage < 0) return null;

  // Letters A–Z (HID 0x04..0x1D) → lowercase keysyms a..z.
  if (usage >= 0x04 && usage <= 0x1D) {
    return String.fromCharCode(0x61 + (usage - 0x04));
  }
  // Digits 1–9 (HID 0x1E..0x26) and 0 (HID 0x27).
  if (usage >= 0x1E && usage <= 0x26) {
    return String.fromCharCode(0x31 + (usage - 0x1E));
  }
  if (usage == 0x27) return '0';

  // F1–F12 (HID 0x3A..0x45).
  if (usage >= 0x3A && usage <= 0x45) {
    return 'F${usage - 0x3A + 1}';
  }
  // F13–F24 (HID 0x68..0x73).
  if (usage >= 0x68 && usage <= 0x73) {
    return 'F${usage - 0x68 + 13}';
  }

  return switch (usage) {
    0x28 => 'Return',
    0x29 => 'Escape',
    0x2A => 'BackSpace',
    0x2B => 'Tab',
    0x2C => 'space',
    0x2D => 'minus',
    0x2E => 'equal',
    0x2F => 'bracketleft',
    0x30 => 'bracketright',
    0x31 => 'backslash',
    0x33 => 'semicolon',
    0x34 => 'apostrophe',
    0x35 => 'grave',
    0x36 => 'comma',
    0x37 => 'period',
    0x38 => 'slash',
    0x39 => 'Caps_Lock',
    0x46 => 'Print',
    0x47 => 'Scroll_Lock',
    0x48 => 'Pause',
    0x49 => 'Insert',
    0x4A => 'Home',
    0x4B => 'Page_Up',
    0x4C => 'Delete',
    0x4D => 'End',
    0x4E => 'Page_Down',
    0x4F => 'Right',
    0x50 => 'Left',
    0x51 => 'Down',
    0x52 => 'Up',
    0x54 => 'KP_Divide',
    0x55 => 'KP_Multiply',
    0x56 => 'KP_Subtract',
    0x57 => 'KP_Add',
    0x58 => 'KP_Enter',
    0x59 => 'KP_1',
    0x5A => 'KP_2',
    0x5B => 'KP_3',
    0x5C => 'KP_4',
    0x5D => 'KP_5',
    0x5E => 'KP_6',
    0x5F => 'KP_7',
    0x60 => 'KP_8',
    0x61 => 'KP_9',
    0x62 => 'KP_0',
    0x63 => 'KP_Decimal',
    0xE0 => 'Control_L',
    0xE1 => 'Shift_L',
    0xE2 => 'Alt_L',
    0xE3 => 'Super_L',
    0xE4 => 'Control_R',
    0xE5 => 'Shift_R',
    0xE6 => 'Alt_R',
    0xE7 => 'Super_R',
    _ => null,
  };
}

/// Formats [chord] into the XDG Shortcuts Specification trigger syntax
/// (`CTRL+SHIFT+m`, `LOGO+SHIFT+d`, `F9`, etc.) for Wayland's
/// `org.freedesktop.portal.GlobalShortcuts` portal.
String? xdgShortcutTriggerFor(GlobalHotkeyChord chord) {
  if (chord.isUnbound) return null;
  final keysym = xdgKeysymForHid(chord.usbHidUsage);
  if (keysym == null) return null;
  final parts = <String>[
    if (chord.control) 'CTRL',
    if (chord.alt) 'ALT',
    if (chord.shift) 'SHIFT',
    if (chord.meta) 'LOGO',
    keysym,
  ];
  return parts.join('+');
}

/// Readable display label for a recorded key without relying on `debugName`
/// (which is stripped in release builds).
String formatHotkeyKeyLabel(KeyEvent event) {
  final physical = event.physicalKey;
  if (physical == PhysicalKeyboardKey.space) return 'Space';
  if (physical == PhysicalKeyboardKey.tab) return 'Tab';
  if (physical == PhysicalKeyboardKey.enter) return 'Enter';
  if (physical == PhysicalKeyboardKey.backspace) return 'Backspace';
  if (physical == PhysicalKeyboardKey.delete) return 'Delete';
  if (physical == PhysicalKeyboardKey.backquote) return '`';
  if (physical == PhysicalKeyboardKey.controlLeft) return 'Left Ctrl';
  if (physical == PhysicalKeyboardKey.controlRight) return 'Right Ctrl';
  if (physical == PhysicalKeyboardKey.shiftLeft) return 'Left Shift';
  if (physical == PhysicalKeyboardKey.shiftRight) return 'Right Shift';
  if (physical == PhysicalKeyboardKey.altLeft) return 'Left Alt';
  if (physical == PhysicalKeyboardKey.altRight) return 'Right Alt';
  if (physical == PhysicalKeyboardKey.metaLeft) return 'Left Super';
  if (physical == PhysicalKeyboardKey.metaRight) return 'Right Super';

  final keyLabel = event.logicalKey.keyLabel.trim();
  if (keyLabel.isNotEmpty) {
    return keyLabel.length == 1 ? keyLabel.toUpperCase() : keyLabel;
  }

  final character = event.character?.trim() ?? '';
  if (character.isNotEmpty) return character.toUpperCase();

  final keysym = xdgKeysymForHid(physical.usbHidUsage);
  if (keysym != null) return keysym.toUpperCase();

  return 'Key 0x${physical.usbHidUsage.toRadixString(16)}';
}
