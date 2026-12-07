import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/utils/home_shortcuts.dart';
import 'package:bonfire/features/spaces/views/keyboard_shortcuts_dialog.dart';
import 'package:bonfire/features/spaces/views/quick_switcher.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _serverKey = 'user@https://accord.test';

AccordSpace _space(String id, String name) =>
    AccordSpace.fromJson({'id': id, 'name': name});

AccordChannel _channel(
  String id,
  String name, {
  String type = 'text',
  String? parentId,
}) => AccordChannel.fromJson({
  'id': id,
  'name': name,
  'type': type,
  if (parentId != null) 'parent_id': parentId,
});

void main() {
  group('QuickSwitcherDialog', () {
    Future<QuickSwitchTarget?> openSwitcher(
      WidgetTester tester, {
      required List<AccordSpace> spaces,
      required Map<String, List<AccordChannel>> channelsBySpace,
      AccordSettings settings = const AccordSettings(),
      required Future<void> Function(WidgetTester tester) interact,
    }) async {
      QuickSwitchTarget? result;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            connectionsControllerProvider.overrideWithValue(
              const ConnectionsState(activeKey: _serverKey),
            ),
            spacesControllerProvider.overrideWithValue(spaces),
            settingsControllerProvider.overrideWithValue(settings),
            for (final entry in channelsBySpace.entries)
              accordChannelsControllerProvider(
                _serverKey,
                entry.key,
              ).overrideWithValue(entry.value),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showQuickSwitcher(context);
                  },
                  child: const Text('Open switcher'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open switcher'));
      await tester.pumpAndSettle();
      await interact(tester);
      return result;
    }

    testWidgets(
      'filters by channel or space, skips categories & hidden spaces, and picks on Enter',
      (tester) async {
        final target = await openSwitcher(
          tester,
          spaces: [
            _space('s1', 'Maison'),
            _space('s2', 'Gaming'),
            _space('s3', 'Hidden'),
          ],
          channelsBySpace: {
            's1': [
              _channel('cat1', 'Text', type: 'category'),
              _channel('c1', 'general', parentId: 'cat1'),
              _channel('c2', 'lounge', type: 'voice'),
            ],
            's2': [_channel('c3', 'general-chat')],
            's3': [_channel('c4', 'secret-general')],
          },
          settings: AccordSettings(
            hiddenSpaces: [ServerEntityKey(_serverKey, 's3').encoded],
          ),
          interact: (tester) async {
            // Categories and hidden-space channels never appear.
            expect(find.byKey(const Key('quick-switcher-cat1')), findsNothing);
            expect(find.byKey(const Key('quick-switcher-c4')), findsNothing);
            expect(find.byKey(const Key('quick-switcher-c1')), findsOneWidget);

            // Typing filters to matching channels; ↓ selects the second hit.
            await tester.enterText(
              find.byKey(const Key('quick-switcher-field')),
              'gen',
            );
            await tester.pump();
            expect(find.byKey(const Key('quick-switcher-c1')), findsOneWidget);
            expect(find.byKey(const Key('quick-switcher-c3')), findsOneWidget);
            expect(find.byKey(const Key('quick-switcher-c2')), findsNothing);

            await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
            await tester.pump();

            await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
          },
        );

        expect(target, isNotNull);
        expect(target!.spaceId, 's2');
        expect(target.channelId, 'c3');
      },
    );

    testWidgets('arrowUp from the top wraps to the last entry and Enter jumps', (
      tester,
    ) async {
      final target = await openSwitcher(
        tester,
        spaces: [_space('s1', 'Maison')],
        channelsBySpace: {
          's1': [
            _channel('c1', 'alpha'),
            _channel('c2', 'beta'),
            _channel('c3', 'gamma'),
          ],
        },
        interact: (tester) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        },
      );

      expect(target?.channelId, 'c3');
    });

    testWidgets('respects saved space order and picks a tapped row', (
      tester,
    ) async {
      final target = await openSwitcher(
        tester,
        spaces: [_space('s1', 'First'), _space('s2', 'Second')],
        channelsBySpace: {
          's1': [_channel('c1', 'room-1')],
          's2': [_channel('c2', 'room-2')],
        },
        settings: AccordSettings(
          spaceOrder: [
            ServerEntityKey(_serverKey, 's2').encoded,
            ServerEntityKey(_serverKey, 's1').encoded,
          ],
        ),
        interact: (tester) async {
          final room2Y = tester
              .getTopLeft(find.byKey(const Key('quick-switcher-c2')))
              .dy;
          final room1Y = tester
              .getTopLeft(find.byKey(const Key('quick-switcher-c1')))
              .dy;
          expect(room2Y, lessThan(room1Y));

          await tester.tap(find.byKey(const Key('quick-switcher-c1')));
          await tester.pumpAndSettle();
        },
      );

      expect(target?.spaceId, 's1');
      expect(target?.channelId, 'c1');
    });

    testWidgets('Escape dismisses with null and unmatched query shows empty text', (
      tester,
    ) async {
      final target = await openSwitcher(
        tester,
        spaces: [_space('s1', 'Maison')],
        channelsBySpace: {
          's1': [_channel('c1', 'general')],
        },
        interact: (tester) async {
          await tester.enterText(
            find.byKey(const Key('quick-switcher-field')),
            'zzzz',
          );
          await tester.pump();
          expect(find.text('No channel matches.'), findsOneWidget);

          await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        },
      );

      expect(target, isNull);
    });
  });

  group('KeyboardShortcutsDialog', () {
    testWidgets('shows effective custom chords, Not bound, and macOS symbols', (
      tester,
    ) async {
      final settings = AccordSettings(
        keybinds: [
          CustomKeybind(
            action: HomeShortcut.quickSwitcher.name,
            keyId: LogicalKeyboardKey.keyP.keyId,
            keyLabel: 'P',
            control: true,
          ),
        ],
        disabledDefaultKeybinds: [
          HomeShortcut.quickSwitcher.name,
          HomeShortcut.toggleMembers.name,
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsControllerProvider.overrideWithValue(settings)],
          child: MaterialApp(
            theme: buildAppTheme(
              AppThemePreset.dark,
            ).copyWith(platform: TargetPlatform.macOS),
            home: const Scaffold(body: KeyboardShortcutsDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Custom replacement shown with macOS Command glyph.
      expect(find.text('⌘+P'), findsOneWidget);
      // Removed built-in shown as Not bound.
      expect(find.text('Not bound'), findsOneWidget);
      // Remaining defaults and composer rows use macOS glyphs.
      expect(find.text('⌥+↑'), findsOneWidget);
      expect(find.text('⌘+⇧+M'), findsOneWidget);
      expect(find.text('⌘+V'), findsOneWidget);
    });
  });
}
