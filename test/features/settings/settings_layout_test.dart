import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/views/accord_settings_screen.dart';
import 'package:bonfire/shared/app_info.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps the screen off Hive (the real controller reads the `accord-settings`
/// box in `build`).
class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();

  @override
  void setReducedMotion(bool enabled) =>
      state = state.copyWith(reducedMotion: enabled);

  @override
  void setUiScale(double scale) => state = state.copyWith(
    uiScale: scale.clamp(AccordSettings.minUiScale, AccordSettings.maxUiScale),
  );

  @override
  void setUiSaturation(double value) =>
      state = state.copyWith(uiSaturation: value.clamp(0.0, 1.0).toDouble());

  @override
  void setSoundsEnabled(bool enabled) =>
      state = state.copyWith(soundsEnabled: enabled);

  @override
  void setSoundEnabled(String name, bool enabled) {
    final disabled = {...state.disabledSounds};
    if (enabled) {
      disabled.remove(name);
    } else {
      disabled.add(name);
    }
    state = state.copyWith(disabledSounds: disabled.toList()..sort());
  }
}

Widget _host({double textScale = 1.0}) => ProviderScope(
  overrides: [
    settingsControllerProvider.overrideWith(_FakeSettingsController.new),
  ],
  child: MaterialApp(
    theme: buildAppTheme(AppThemePreset.dark),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: const AccordSettingsScreen(),
  ),
);

Future<void> _pumpAt(
  WidgetTester tester,
  Size size, {
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(textScale: textScale));
  await tester.pump();
}

Finder _sidebar() => find.byKey(const ValueKey('settings-sidebar'));
Finder _contentColumn() =>
    find.byKey(const ValueKey('settings-content-column'));

/// `SectionHeader` uppercases its label, so section headings never collide with
/// the sidebar's mixed-case category labels.
Finder _section(String title) => find.text(title.toUpperCase());

Future<void> _selectCategory(WidgetTester tester, String label) async {
  final target = find.descendant(of: _sidebar(), matching: find.text(label));
  final scrollable = find.descendant(
    of: _sidebar(),
    matching: find.byType(Scrollable),
  );
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 200, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  group('narrow layout', () {
    testWidgets('stays the single flat ListView with no sidebar', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(600, 900));

      expect(_sidebar(), findsNothing);
      expect(_contentColumn(), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
    });

    testWidgets('still shows all sections and Log out in one scroll', (
      tester,
    ) async {
      // Tall viewport so the whole (lazy) list is laid out at once.
      await _pumpAt(tester, const Size(600, 8000));

      for (final title in const [
        'Appearance',
        'Accessibility',
        'Notifications',
        'Sounds',
        'Voice & Video',
        'Text & Images',
        'Account',
        'Server Directory',
        'Updates',
        'Backup',
        'Developer',
        'About',
      ]) {
        expect(_section(title), findsOneWidget, reason: title);
      }
      // The sub-page tiles are still tiles on narrow layouts.
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Privacy & Data'), findsOneWidget);
      expect(find.byKey(const Key('settings-keybinds-tile')), findsOneWidget);
      // Full keybinds editor stays tucked behind its sub-page on narrow views.
      expect(find.byKey(const Key('keybinds-add')), findsNothing);
      expect(find.text('Log out'), findsOneWidget);
    });

    testWidgets('tapping the narrow Keybinds tile opens the dedicated screen', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(600, 8000));

      await tester.tap(find.byKey(const Key('settings-keybinds-tile')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('keybinds-add')), findsOneWidget);
      expect(_section('Built-in keybinds'), findsOneWidget);
    });
  });

  group('wide layout', () {
    testWidgets(
      'shows grouped sidebar categories and keeps Log out reachable',
      (tester) async {
        await _pumpAt(tester, const Size(1400, 900));

        expect(_sidebar(), findsOneWidget);
        for (final group in SettingsGroup.values) {
          expect(
            find.descendant(
              of: _sidebar(),
              matching: find.text(group.label.toUpperCase()),
            ),
            findsOneWidget,
            reason: group.label,
          );
        }
        for (final category in SettingsCategory.values) {
          expect(
            find.descendant(
              of: _sidebar(),
              matching: find.text(category.label),
            ),
            findsOneWidget,
            reason: category.label,
          );
        }
        expect(
          find.descendant(of: _sidebar(), matching: find.text('Log out')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Privacy & Safety and Connections are categories of their own',
      (tester) async {
        await _pumpAt(tester, const Size(1400, 900));

        // My Account is the default category, without the sub-page tiles.
        expect(_section('Account'), findsOneWidget);
        expect(find.text('Privacy & Data'), findsNothing);
        expect(
          find.descendant(
            of: _contentColumn(),
            matching: find.text('Connections'),
          ),
          findsNothing,
        );

        // Privacy content itself is in its pane, not behind a pushed route.
        await _selectCategory(tester, 'Privacy & Safety');
        expect(find.text('Request Data Export'), findsOneWidget);
        expect(_section('Data retention'), findsOneWidget);

        await _selectCategory(tester, 'Connections');
        expect(_section('Connections'), findsOneWidget);
      },
    );

    testWidgets('every section is reachable from one of the categories', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 1600));

      const expected = <String, List<String>>{
        'Appearance': ['Appearance'],
        'Accessibility': ['Accessibility'],
        'Voice & Video': ['Voice & Video'],
        'Text & Images': ['Text & Images'],
        'Notifications': ['Notifications', 'Sounds'],
        'Advanced': ['Developer', 'Server Directory'],
        'System': ['Updates', 'Backup'],
        'About': ['About'],
        'My Account': ['Account'],
      };
      for (final entry in expected.entries) {
        await _selectCategory(tester, entry.key);
        for (final title in entry.value) {
          expect(
            _section(title),
            findsOneWidget,
            reason: '${entry.key}/$title',
          );
        }
      }
      await _selectCategory(tester, 'Keybinds');
      expect(_section('Keybinds'), findsOneWidget);
      expect(_section('Built-in keybinds'), findsOneWidget);
      expect(find.byKey(const Key('keybinds-add')), findsOneWidget);
    });

    testWidgets('keeps one ordered content column at every desktop width', (
      tester,
    ) async {
      for (final width in const [1000.0, 1200.0, 1700.0, 3440.0]) {
        await _pumpAt(tester, Size(width, 900));
        expect(_sidebar(), findsOneWidget, reason: '$width');
        expect(_contentColumn(), findsOneWidget, reason: '$width');
        expect(
          tester.getSize(_contentColumn()).width,
          lessThanOrEqualTo(kSettingsContentMaxWidth),
          reason: '$width',
        );
      }
    });

    testWidgets('preserves the notifications pane scan order', (tester) async {
      await _pumpAt(tester, const Size(1400, 3000));
      await _selectCategory(tester, 'Notifications');
      final headings = [_section('Notifications'), _section('Sounds')];
      for (var i = 1; i < headings.length; i++) {
        expect(
          tester.getTopLeft(headings[i]).dy,
          greaterThan(tester.getTopLeft(headings[i - 1]).dy),
        );
      }
    });

    testWidgets('sidebar categories expose an explicit keyboard order', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 900));

      for (final category in SettingsCategory.values) {
        final order = tester.widget<FocusTraversalOrder>(
          find.byKey(ValueKey('settings-category-${category.name}')),
        );
        expect(
          (order.order as NumericFocusOrder).order,
          category.index.toDouble(),
        );
      }
    });

    testWidgets('holds up at 150% UI scale', (tester) async {
      // `uiScale` is applied as a TextScaler, so the logical-pixel breakpoints
      // are unchanged; only the rows get taller.
      await _pumpAt(tester, const Size(1200, 900), textScale: 1.5);

      expect(_sidebar(), findsOneWidget);
      expect(_contentColumn(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _selectCategory(tester, 'Appearance');
      expect(_section('Appearance'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _selectCategory(tester, 'Keybinds');
      expect(_section('Keybinds'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('accessibility controls render and update settings state', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 900));
      await _selectCategory(tester, 'Accessibility');

      final reducedMotionFinder = find.byKey(
        const Key('settings-reduced-motion'),
      );
      final uiScaleFinder = find.byKey(const Key('settings-ui-scale'));
      final saturationFinder = find.byKey(const Key('settings-saturation'));

      expect(
        tester.widget<SwitchListTile>(reducedMotionFinder).value,
        isFalse,
      );
      await tester.tap(reducedMotionFinder);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(reducedMotionFinder).value, isTrue);

      final scaleSlider = tester.widget<Slider>(uiScaleFinder);
      expect(scaleSlider.value, 1.0);
      scaleSlider.onChanged!(1.2);
      await tester.pump();
      expect(tester.widget<Slider>(uiScaleFinder).value, 1.2);
      expect(find.text('120%'), findsOneWidget);

      final satSlider = tester.widget<Slider>(saturationFinder);
      expect(satSlider.value, 1.0);
      satSlider.onChanged!(0.4);
      await tester.pump();
      expect(tester.widget<Slider>(saturationFinder).value, 0.4);
      expect(find.text('40%'), findsOneWidget);
    });

    testWidgets('per-sound switches toggle individually and obey master gate', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 1600));
      await _selectCategory(tester, 'Notifications');

      for (final (name, _) in SoundManager.userSounds) {
        final tileFinder = find.byKey(Key('settings-sound-$name'));
        expect(tileFinder, findsOneWidget, reason: name);
        expect(tester.widget<SwitchListTile>(tileFinder).value, isTrue);
      }

      const msgSwitch = Key('settings-sound-message_received');
      const msgPreview = Key('settings-sound-preview-message_received');

      await tester.tap(find.byKey(msgSwitch));
      await tester.pump();
      expect(tester.widget<SwitchListTile>(find.byKey(msgSwitch)).value, isFalse);
      // Muted sounds still keep their Listen button enabled for previewing.
      expect(
        tester.widget<IconButton>(find.byKey(msgPreview)).onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(msgPreview));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Turning off master sounds disables all per-sound toggles and previews.
      await tester.tap(find.byKey(const Key('settings-sounds-enabled')));
      await tester.pump();
      expect(
        tester.widget<SwitchListTile>(find.byKey(msgSwitch)).onChanged,
        isNull,
      );
      expect(
        tester.widget<IconButton>(find.byKey(msgPreview)).onPressed,
        isNull,
      );
    });
  });

  // Apple rejected 0.2.16 under guideline 2.2 partly because the store build
  // shipped a live GitHub self-updater and a Developer Mode / local MCP server
  // toggle — both of which read as an unfinished, non-store build (#292).
  group('app store builds', () {
    setUp(() => debugAppStoreBuild = true);
    tearDown(() => debugAppStoreBuild = null);

    testWidgets('hide the Updates section in the narrow layout', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(600, 8000));

      expect(_section('Updates'), findsNothing);
      // The rest of System is untouched.
      expect(_section('Backup'), findsOneWidget);
    });

    testWidgets('hide the Updates section in the wide System pane', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 900));
      await _selectCategory(tester, 'System');

      expect(_section('Updates'), findsNothing);
      expect(_section('Backup'), findsOneWidget);
    });

    testWidgets('hide Developer Mode (it implies a non-store build)', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 900));
      await _selectCategory(tester, 'Advanced');

      expect(_section('Developer'), findsNothing);
      expect(find.text('Developer Mode'), findsNothing);
      expect(_section('Server Directory'), findsOneWidget);
    });
  });

  group('platforms without a local MCP server (mobile / web)', () {
    setUp(() => debugDeveloperModeAvailable = false);
    tearDown(() => debugDeveloperModeAvailable = null);

    testWidgets('hide Developer Mode in the narrow layout', (tester) async {
      await _pumpAt(tester, const Size(600, 8000));

      expect(_section('Developer'), findsNothing);
      expect(find.text('Developer Mode'), findsNothing);
      // Neighbouring sections still render, so nothing else was dropped.
      expect(_section('Backup'), findsOneWidget);
      expect(_section('About'), findsOneWidget);
    });

    testWidgets('hide Developer Mode in the wide Advanced pane', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 900));
      await _selectCategory(tester, 'Advanced');

      expect(_section('Developer'), findsNothing);
      expect(_section('Server Directory'), findsOneWidget);
    });

    testWidgets('the Updates section is untouched (sideload keeps it)', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1400, 900));
      await _selectCategory(tester, 'System');

      expect(_section('Updates'), findsOneWidget);
    });
  });
}
