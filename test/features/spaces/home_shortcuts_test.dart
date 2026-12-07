import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/spaces/utils/home_shortcuts.dart';
import 'package:bonfire/features/spaces/views/quick_switcher.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AccordChannel _channel(String id, {String type = 'text', String? parent}) =>
    AccordChannel.fromJson({
      'id': id,
      'name': id,
      'type': type,
      if (parent != null) 'parent_id': parent,
    });

void main() {
  group('matchHomeShortcut', () {
    test('maps every built-in Ctrl/Alt chord', () {
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.quickSwitcher,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.arrowUp,
          control: false,
          shift: false,
          alt: true,
        ),
        HomeShortcut.previousChannel,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.arrowDown,
          control: false,
          shift: false,
          alt: true,
        ),
        HomeShortcut.nextChannel,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.arrowUp,
          control: true,
          shift: false,
          alt: true,
        ),
        HomeShortcut.previousSpace,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.arrowDown,
          control: true,
          shift: false,
          alt: true,
        ),
        HomeShortcut.nextSpace,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyM,
          control: true,
          shift: true,
          alt: false,
        ),
        HomeShortcut.toggleMute,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyD,
          control: true,
          shift: true,
          alt: false,
        ),
        HomeShortcut.toggleDeafen,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyU,
          control: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.toggleMembers,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.comma,
          control: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.openSettings,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.slash,
          control: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.showShortcuts,
      );
    });

    test('accepts macOS Meta (Cmd) equivalents alongside Ctrl', () {
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: false,
          meta: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.quickSwitcher,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.arrowDown,
          control: false,
          meta: true,
          shift: false,
          alt: true,
        ),
        HomeShortcut.nextSpace,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyM,
          control: false,
          meta: true,
          shift: true,
          alt: false,
        ),
        HomeShortcut.toggleMute,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.comma,
          control: false,
          meta: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.openSettings,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.slash,
          control: false,
          meta: true,
          shift: false,
          alt: false,
        ),
        HomeShortcut.showShortcuts,
      );
    });

    test('a plain or differently modified key is nobody\'s shortcut', () {
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: false,
          shift: false,
          alt: false,
        ),
        isNull,
      );
      // Ctrl+Shift+K is not Ctrl+K: typing must never jump channels.
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: true,
          shift: true,
          alt: false,
        ),
        isNull,
      );
      // Cmd+Shift+K is not Cmd+K either.
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: false,
          meta: true,
          shift: true,
          alt: false,
        ),
        isNull,
      );
    });

    test('describe formats Windows/Linux and macOS chords', () {
      final mute = defaultBindingFor(HomeShortcut.toggleMute);
      expect(mute.describe(), 'Ctrl+Shift+M');
      expect(mute.describe(mac: true), '⌘+⇧+M');

      final up = defaultBindingFor(HomeShortcut.previousChannel);
      expect(up.describe(), 'Alt+↑');
      expect(up.describe(mac: true), '⌥+↑');

      final prevSpace = defaultBindingFor(HomeShortcut.previousSpace);
      expect(prevSpace.describe(), 'Ctrl+Alt+↑');
      expect(prevSpace.describe(mac: true), '⌘+⌥+↑');

      final switcher = defaultBindingFor(HomeShortcut.quickSwitcher);
      expect(switcher.describe(), 'Ctrl+K');
      expect(switcher.describe(mac: true), '⌘+K');
    });

    test('composerShortcutRowsFor adapts Ctrl/Shift to macOS symbols', () {
      final desktop = composerShortcutRowsFor(mac: false);
      final mac = composerShortcutRowsFor(mac: true);
      expect(desktop.map((r) => r.$1), containsAll(['Shift+Enter', 'Ctrl+V']));
      expect(mac.map((r) => r.$1), containsAll(['⇧+Enter', '⌘+V']));
    });

    test('isFunctionKey identifies F1–F24 only', () {
      expect(isFunctionKey(LogicalKeyboardKey.f1), isTrue);
      expect(isFunctionKey(LogicalKeyboardKey.f12), isTrue);
      expect(isFunctionKey(LogicalKeyboardKey.f24), isTrue);
      expect(isFunctionKey(LogicalKeyboardKey.keyA), isFalse);
      expect(isFunctionKey(LogicalKeyboardKey.space), isFalse);
    });
  });

  group('CustomKeybind serialization & custom matching', () {
    test('a recorded keybind triggers its action and wins over a built-in', () {
      final custom = [
        CustomKeybind(
          action: HomeShortcut.toggleMute.name,
          keyId: LogicalKeyboardKey.keyK.keyId,
          keyLabel: 'K',
          control: true,
        ),
      ];
      // Ctrl+K / Cmd+K is the built-in quick switcher; the user bound it to mute.
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: true,
          shift: false,
          alt: false,
          custom: custom,
        ),
        HomeShortcut.toggleMute,
      );
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: false,
          meta: true,
          shift: false,
          alt: false,
          custom: custom,
        ),
        HomeShortcut.toggleMute,
      );
      expect(effectiveBindings(custom).first.describe(), 'Ctrl+K');
      expect(effectiveBindings(custom).first.describe(mac: true), '⌘+K');
    });

    test('a recorded keybind also matches on its physical key', () {
      final custom = [
        CustomKeybind(
          action: HomeShortcut.toggleDeafen.name,
          keyId: LogicalKeyboardKey.keyJ.keyId,
          physicalKey: PhysicalKeyboardKey.keyJ.usbHidUsage,
          keyLabel: 'J',
          control: true,
          shift: true,
        ),
      ];
      // Ctrl held: the platform reported an unlabelled logical key for J.
      expect(
        matchHomeShortcut(
          pressed: const LogicalKeyboardKey(0x1100000094),
          control: true,
          shift: true,
          alt: false,
          physicalPressed: PhysicalKeyboardKey.keyJ.usbHidUsage,
          custom: custom,
        ),
        HomeShortcut.toggleDeafen,
      );
    });

    test('a removed built-in no longer fires, a replacement does', () {
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyK,
          control: true,
          shift: false,
          alt: false,
          disabledDefaults: [HomeShortcut.quickSwitcher.name],
        ),
        isNull,
      );
      final custom = [
        CustomKeybind(
          action: HomeShortcut.quickSwitcher.name,
          keyId: LogicalKeyboardKey.keyP.keyId,
          keyLabel: 'P',
          control: true,
        ),
      ];
      expect(
        matchHomeShortcut(
          pressed: LogicalKeyboardKey.keyP,
          control: true,
          shift: false,
          alt: false,
          custom: custom,
          disabledDefaults: [HomeShortcut.quickSwitcher.name],
        ),
        HomeShortcut.quickSwitcher,
      );
    });

    test('an unrecorded or unknown keybind is ignored', () {
      final custom = [
        CustomKeybind(action: HomeShortcut.toggleMute.name),
        const CustomKeybind(action: 'no-such-action', keyId: 0x61),
      ];
      expect(effectiveBindings(custom).length, homeShortcutBindings.length);
    });

    test('round-trips every field through json', () {
      const keybind = CustomKeybind(
        action: 'nextChannel',
        keyId: 0x100000301,
        physicalKey: 0x00070051,
        keyLabel: '↓',
        control: true,
        shift: true,
        alt: true,
      );
      final restored = CustomKeybind.fromJson(keybind.toJson());
      expect(restored, keybind);
      expect(restored.hashCode, keybind.hashCode);
      expect(restored.isRecorded, isTrue);
    });

    test('fromJson tolerates missing and malformed fields safely', () {
      final empty = CustomKeybind.fromJson(const {});
      expect(empty.action, '');
      expect(empty.keyId, 0);
      expect(empty.physicalKey, 0);
      expect(empty.keyLabel, '');
      expect(empty.control, isFalse);
      expect(empty.shift, isFalse);
      expect(empty.alt, isFalse);
      expect(empty.isRecorded, isFalse);

      final malformed = CustomKeybind.fromJson(const {
        'action': 42,
        'keyId': 'not-a-number',
        'physicalKey': null,
        'control': 'yes',
        'shift': true,
      });
      expect(malformed.action, '42');
      expect(malformed.keyId, 0);
      expect(malformed.physicalKey, 0);
      expect(malformed.control, isFalse);
      expect(malformed.shift, isTrue);
    });

    test('copyWith updates selected fields and preserves the rest', () {
      const original = CustomKeybind(
        action: 'toggleMute',
        keyId: 0x6d,
        physicalKey: 0x00070010,
        keyLabel: 'M',
        control: true,
      );
      final updated = original.copyWith(action: 'toggleDeafen', shift: true);
      expect(updated.action, 'toggleDeafen');
      expect(updated.keyId, 0x6d);
      expect(updated.physicalKey, 0x00070010);
      expect(updated.keyLabel, 'M');
      expect(updated.control, isTrue);
      expect(updated.shift, isTrue);
      expect(updated.alt, isFalse);
    });
  });

  group('physicalKeyName', () {
    test('names letters, digits, function, punctuation, nav and numpad keys', () {
      expect(physicalKeyName(PhysicalKeyboardKey.keyA.usbHidUsage), 'A');
      expect(physicalKeyName(PhysicalKeyboardKey.keyP.usbHidUsage), 'P');
      expect(physicalKeyName(PhysicalKeyboardKey.keyZ.usbHidUsage), 'Z');
      expect(physicalKeyName(PhysicalKeyboardKey.digit1.usbHidUsage), '1');
      expect(physicalKeyName(PhysicalKeyboardKey.digit0.usbHidUsage), '0');
      expect(physicalKeyName(PhysicalKeyboardKey.f1.usbHidUsage), 'F1');
      expect(physicalKeyName(PhysicalKeyboardKey.f5.usbHidUsage), 'F5');
      expect(physicalKeyName(PhysicalKeyboardKey.f24.usbHidUsage), 'F24');
      expect(physicalKeyName(PhysicalKeyboardKey.slash.usbHidUsage), '/');
      expect(physicalKeyName(PhysicalKeyboardKey.comma.usbHidUsage), ',');
      expect(physicalKeyName(PhysicalKeyboardKey.arrowUp.usbHidUsage), '↑');
      expect(physicalKeyName(PhysicalKeyboardKey.arrowLeft.usbHidUsage), '←');
      expect(
        physicalKeyName(PhysicalKeyboardKey.numpad0.usbHidUsage),
        'Numpad 0',
      );
      expect(
        physicalKeyName(PhysicalKeyboardKey.numpad9.usbHidUsage),
        'Numpad 9',
      );
      expect(physicalKeyName(0x1234), isNull);
    });
  });

  group('orderedNavigableChannelIds', () {
    test('walks the list the way the sidebar draws it, skipping categories', () {
      final channels = [
        _channel('cat-a', type: 'category'),
        _channel('a1', parent: 'cat-a'),
        _channel('loose'),
        _channel('cat-b', type: 'category'),
        _channel('b1', type: 'voice', parent: 'cat-b'),
        _channel('a2', parent: 'cat-a'),
      ];
      expect(orderedNavigableChannelIds(channels), [
        'loose',
        'a1',
        'a2',
        'b1',
      ]);
    });
  });

  group('adjacentId', () {
    test('steps forward and back, wrapping at the ends', () {
      const ids = ['a', 'b', 'c'];
      expect(adjacentId(ids, 'a', forward: true), 'b');
      expect(adjacentId(ids, 'c', forward: true), 'a');
      expect(adjacentId(ids, 'a', forward: false), 'c');
    });

    test('starts from an end when nothing is current', () {
      const ids = ['a', 'b'];
      expect(adjacentId(ids, null, forward: true), 'a');
      expect(adjacentId(ids, 'zz', forward: false), 'b');
      expect(adjacentId(const [], 'a', forward: true), isNull);
    });
  });

  group('orderBySavedOrder', () {
    test('saved order first, then the rest as given', () {
      expect(orderBySavedOrder(['x', 'y', 'z'], ['z', 'gone', 'x']), [
        'z',
        'x',
        'y',
      ]);
    });
  });

  group('filterQuickSwitchEntries', () {
    final entries = [
      QuickSwitchEntry(
        spaceId: 's1',
        spaceName: 'Maison',
        channel: _channel('general'),
      ),
      QuickSwitchEntry(
        spaceId: 's1',
        spaceName: 'Maison',
        channel: _channel('chill', type: 'voice'),
      ),
      QuickSwitchEntry(
        spaceId: 's2',
        spaceName: 'Gaming',
        channel: _channel('general-chat'),
      ),
      QuickSwitchEntry(
        spaceId: 's2',
        spaceName: 'Gaming',
        channel: _channel('re-general'),
      ),
    ];

    test('prefix matches rank before substring and space-name matches', () {
      final names = filterQuickSwitchEntries(
        entries,
        'GEN',
      ).map((e) => e.channelName).toList();
      expect(names, ['general', 'general-chat', 're-general']);
      final bySpace = filterQuickSwitchEntries(
        entries,
        'gam',
      ).map((e) => e.channelName).toList();
      expect(bySpace, ['general-chat', 're-general']);
    });

    test('an empty query lists everything, capped', () {
      expect(filterQuickSwitchEntries(entries, '  ').length, 4);
      expect(filterQuickSwitchEntries(entries, '', limit: 2).length, 2);
    });
  });
}
