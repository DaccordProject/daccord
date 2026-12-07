import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/spaces/utils/home_shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Exercises [matchHomeShortcutEvent] against a real [HardwareKeyboard], the
/// exact entry point `AccordHomeScreen`'s hardware-level handler calls.
void main() {
  HomeShortcut? seen;
  List<CustomKeybind> custom = const [];
  List<String> disabledDefaults = const [];

  bool handler(KeyEvent event) {
    final matched = matchHomeShortcutEvent(
      event,
      custom: custom,
      disabledDefaults: disabledDefaults,
    );
    if (matched != null) {
      seen = matched;
      return true;
    }
    return false;
  }

  setUp(() {
    seen = null;
    custom = const [];
    disabledDefaults = const [];
    HardwareKeyboard.instance.addHandler(handler);
  });

  tearDown(() => HardwareKeyboard.instance.removeHandler(handler));

  testWidgets('Ctrl+K reaches the matcher as the quick switcher', (
    tester,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    expect(seen, HomeShortcut.quickSwitcher);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  });

  testWidgets('macOS Cmd+K (Meta+K) also opens the quick switcher', (
    tester,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    expect(seen, HomeShortcut.quickSwitcher);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  });

  testWidgets('Alt+↓ is the next channel, Ctrl+Alt+↓ and Cmd+Alt+↑ step spaces', (
    tester,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    expect(seen, HomeShortcut.nextChannel);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    expect(seen, HomeShortcut.nextSpace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    expect(seen, HomeShortcut.previousSpace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  });

  testWidgets('voice, member list, settings, and cheat-sheet chords match', (
    tester,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyM);
    expect(seen, HomeShortcut.toggleMute);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyM);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
    expect(seen, HomeShortcut.toggleDeafen);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyU);
    expect(seen, HomeShortcut.toggleMembers);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyU);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.comma);
    expect(seen, HomeShortcut.openSettings);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.comma);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
    expect(seen, HomeShortcut.showShortcuts);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  });

  testWidgets('custom keybinds override defaults and disabled defaults stop firing', (
    tester,
  ) async {
    custom = [
      CustomKeybind(
        action: HomeShortcut.toggleMute.name,
        keyId: LogicalKeyboardKey.keyP.keyId,
        physicalKey: PhysicalKeyboardKey.keyP.usbHidUsage,
        keyLabel: 'P',
        control: true,
      ),
    ];
    disabledDefaults = [HomeShortcut.quickSwitcher.name];

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    expect(seen, isNull);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyP);
    expect(seen, HomeShortcut.toggleMute);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  });

  testWidgets('key-up alone does not fire a shortcut', (tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    expect(seen, HomeShortcut.quickSwitcher);
    seen = null;
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
    expect(seen, isNull);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  });
}
