import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/settings/views/keybinds_section.dart';
import 'package:bonfire/features/spaces/utils/home_shortcuts.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory [SettingsController] so widget tests never need a Hive box.
class _InMemorySettingsController extends SettingsController {
  _InMemorySettingsController([this._initial = const AccordSettings()]);

  final AccordSettings _initial;

  @override
  AccordSettings build() => _initial;

  @override
  void setKeybinds(List<CustomKeybind> keybinds) {
    state = state.copyWith(keybinds: List.unmodifiable(keybinds));
  }

  @override
  void setDisabledDefaultKeybinds(Iterable<String> actions) {
    state = state.copyWith(
      disabledDefaultKeybinds: List.unmodifiable(actions.toSet()),
    );
  }
}

void main() {
  Future<ProviderContainer> mountKeybinds(
    WidgetTester tester, {
    AccordSettings initial = const AccordSettings(),
    TargetPlatform platform = TargetPlatform.linux,
    Size size = const Size(900, 1200),
    double textScale = 1.0,
    bool standaloneScreen = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        settingsControllerProvider.overrideWith(
          () => _InMemorySettingsController(initial),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark).copyWith(platform: platform),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: standaloneScreen
              ? const KeybindsSettingsScreen()
              : const Scaffold(
                  body: SingleChildScrollView(child: KeybindsSection()),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  group('KeybindsSection recording and management', () {
    testWidgets('adds a custom keybind, records Ctrl+P, and ignores modifier-only', (
      tester,
    ) async {
      final container = await mountKeybinds(tester);

      await tester.tap(find.byKey(const Key('keybinds-add')));
      await tester.pump();
      expect(container.read(settingsControllerProvider).keybinds.length, 1);

      await tester.tap(find.byKey(const ValueKey('keybind-record-0')));
      await tester.pump();
      expect(find.text('Press a key…'), findsOneWidget);

      // Pressing a modifier alone stays in recording mode.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.text('Press a key…'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      final saved = container.read(settingsControllerProvider).keybinds.single;
      expect(saved.action, HomeShortcut.quickSwitcher.name);
      expect(saved.control, isTrue);
      expect(saved.shift, isFalse);
      expect(saved.alt, isFalse);
      expect(saved.keyId, LogicalKeyboardKey.keyP.keyId);
      expect(saved.physicalKey, PhysicalKeyboardKey.keyP.usbHidUsage);
      expect(saved.keyLabel, 'P');
      expect(find.text('Ctrl+P'), findsOneWidget);
    });

    testWidgets('records macOS Cmd+Shift+J and displays macOS glyphs', (
      tester,
    ) async {
      final container = await mountKeybinds(
        tester,
        platform: TargetPlatform.macOS,
      );

      await tester.tap(find.byKey(const Key('keybinds-add')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('keybind-record-0')));
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();

      final saved = container.read(settingsControllerProvider).keybinds.single;
      expect(saved.control, isTrue);
      expect(saved.shift, isTrue);
      expect(saved.keyLabel, 'J');
      expect(find.text('⌘+⇧+J'), findsOneWidget);
      expect(find.text('Also on ⌘+/ anywhere in the app'), findsOneWidget);
    });

    testWidgets('Escape cancels recording without modifying the keybind', (
      tester,
    ) async {
      final container = await mountKeybinds(
        tester,
        initial: AccordSettings(
          keybinds: [CustomKeybind(action: HomeShortcut.toggleMute.name)],
        ),
      );

      await tester.tap(find.byKey(const ValueKey('keybind-record-0')));
      await tester.pump();
      expect(find.text('Press a key…'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(find.text('Record keybind'), findsOneWidget);
      expect(
        container.read(settingsControllerProvider).keybinds.single.isRecorded,
        isFalse,
      );
    });

    testWidgets(
      'removing an earlier row keeps remaining row action dropdown accurate',
      (tester) async {
        final container = await mountKeybinds(
          tester,
          initial: AccordSettings(
            keybinds: [
              CustomKeybind(action: HomeShortcut.quickSwitcher.name),
              CustomKeybind(action: HomeShortcut.toggleMute.name),
            ],
          ),
        );

        await tester.tap(find.byKey(const ValueKey('keybind-remove-0')));
        await tester.pumpAndSettle();

        expect(
          container.read(settingsControllerProvider).keybinds.single.action,
          HomeShortcut.toggleMute.name,
        );
        final dropdown = tester.widget<DropdownButtonFormField<String>>(
          find.byKey(
            ValueKey('keybind-action-0-${HomeShortcut.toggleMute.name}'),
          ),
        );
        expect(dropdown.initialValue, HomeShortcut.toggleMute.name);
      },
    );

    testWidgets('built-in chords can be re-recorded, removed, and restored', (
      tester,
    ) async {
      final container = await mountKeybinds(tester);

      // Remove Ctrl+K built-in.
      await tester.tap(
        find.byKey(const ValueKey('builtin-remove-quickSwitcher')),
      );
      await tester.pump();
      expect(
        container.read(settingsControllerProvider).disabledDefaultKeybinds,
        contains(HomeShortcut.quickSwitcher.name),
      );
      expect(find.text('Removed'), findsOneWidget);

      // Re-record quickSwitcher to Ctrl+P.
      await tester.tap(
        find.byKey(const ValueKey('builtin-record-quickSwitcher')),
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyP);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(find.text('Built-in Ctrl+K replaced'), findsOneWidget);
      expect(
        container
            .read(settingsControllerProvider)
            .keybinds
            .any(
              (k) =>
                  k.action == HomeShortcut.quickSwitcher.name &&
                  k.keyLabel == 'P' &&
                  k.control,
            ),
        isTrue,
      );

      // Restore built-in: clears both replacement and disabled flag.
      await tester.tap(
        find.byKey(const ValueKey('builtin-restore-quickSwitcher')),
      );
      await tester.pump();
      expect(
        container.read(settingsControllerProvider).disabledDefaultKeybinds,
        isNot(contains(HomeShortcut.quickSwitcher.name)),
      );
      expect(
        container
            .read(settingsControllerProvider)
            .keybinds
            .where((k) => k.action == HomeShortcut.quickSwitcher.name),
        isEmpty,
      );
    });

    testWidgets(
      'touch platforms show external keyboard scope and fit narrow viewports',
      (tester) async {
        await mountKeybinds(
          tester,
          platform: TargetPlatform.iOS,
          size: const Size(360, 740),
          textScale: 1.5,
          standaloneScreen: true,
          initial: AccordSettings(
            keybinds: [
              CustomKeybind(
                action: HomeShortcut.toggleMute.name,
                keyId: LogicalKeyboardKey.keyM.keyId,
                keyLabel: 'M',
                control: true,
                shift: true,
              ),
            ],
          ),
        );

        expect(
          find.textContaining('external hardware keyboard'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('keybindKeyLabel', () {
    test('uses printable character, special symbols, and physical fallback', () {
      expect(
        keybindKeyLabel(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyA,
            logicalKey: LogicalKeyboardKey.keyA,
            character: 'a',
            timeStamp: Duration.zero,
          ),
        ),
        'A',
      );
      expect(
        keybindKeyLabel(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.arrowUp,
            logicalKey: LogicalKeyboardKey.arrowUp,
            timeStamp: Duration.zero,
          ),
        ),
        '↑',
      );
      expect(
        keybindKeyLabel(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.space,
            logicalKey: LogicalKeyboardKey.space,
            timeStamp: Duration.zero,
          ),
        ),
        'Space',
      );
      // Windows Ctrl+P: unlabelled synthetic logical key falls back to physical.
      expect(
        keybindKeyLabel(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyP,
            logicalKey: LogicalKeyboardKey(0x1100000094),
            character: '\x10',
            timeStamp: Duration.zero,
          ),
        ),
        'P',
      );
      expect(
        keybindKeyLabel(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f8,
            logicalKey: LogicalKeyboardKey.f8,
            timeStamp: Duration.zero,
          ),
        ),
        'F8',
      );
    });
  });
}
