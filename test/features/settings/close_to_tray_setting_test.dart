import 'dart:io';

import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/views/accord_settings_screen.dart';
import 'package:bonfire/shared/services/desktop_tray.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

const _switchKey = Key('settings-close-to-tray');

/// Keeps widget tests off Hive — persistence is exercised directly against a
/// temporary Hive box below.
class _MemorySettingsController extends SettingsController {
  final List<bool> closeToTrayWrites = [];

  @override
  AccordSettings build() => const AccordSettings();

  @override
  void setCloseToTray(bool enabled) {
    closeToTrayWrites.add(enabled);
    state = state.copyWith(closeToTray: enabled);
  }
}

Future<_MemorySettingsController> _pumpSettings(WidgetTester tester) async {
  final settings = _MemorySettingsController();
  tester.view.physicalSize = const Size(600, 8000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [settingsControllerProvider.overrideWith(() => settings)],
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: const AccordSettingsScreen(),
      ),
    ),
  );
  await tester.pump();
  return settings;
}

void main() {
  tearDown(() => debugDesktopTraySupported = null);

  test('AccordSettings.closeToTray defaults to true and round-trips JSON', () {
    const defaults = AccordSettings();
    expect(defaults.closeToTray, isTrue);

    final disabled = defaults.copyWith(closeToTray: false);
    expect(AccordSettings.fromJson(disabled.toJson()).closeToTray, isFalse);

    // Missing key in older saved settings falls back to true.
    expect(AccordSettings.fromJson(const {}).closeToTray, isTrue);
  });

  group('SettingsController.setCloseToTray persistence', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('accord-close-tray-test');
      Hive.init(tempDir.path);
      await Hive.openBox('accord-settings');
    });

    tearDown(() async {
      await Hive.deleteBoxFromDisk('accord-settings');
      await Hive.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('persists closeToTray through the accord-settings Hive box', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(settingsControllerProvider).closeToTray, isTrue);

      container
          .read(settingsControllerProvider.notifier)
          .setCloseToTray(false);

      expect(container.read(settingsControllerProvider).closeToTray, isFalse);
      expect(
        Hive.box('accord-settings').get('settings'),
        containsPair('closeToTray', false),
      );
    });
  });

  testWidgets('Close to system tray toggle is shown on desktop and writes', (
    tester,
  ) async {
    debugDesktopTraySupported = true;
    final settings = await _pumpSettings(tester);

    expect(find.byKey(_switchKey), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byKey(_switchKey)).value,
      isTrue,
    );

    await tester.tap(find.byKey(_switchKey));
    await tester.pump();

    expect(settings.closeToTrayWrites, [false]);
    expect(
      tester.widget<SwitchListTile>(find.byKey(_switchKey)).value,
      isFalse,
    );
  });

  testWidgets('Close to system tray toggle is hidden outside desktop', (
    tester,
  ) async {
    debugDesktopTraySupported = false;
    await _pumpSettings(tester);

    expect(find.byKey(_switchKey), findsNothing);
    // Neighboring settings in Appearance remain visible.
    expect(find.text('Show embeds and link previews'), findsOneWidget);
  });
}
