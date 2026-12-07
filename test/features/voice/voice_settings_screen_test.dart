import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/views/voice_settings_screen.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Settings held in memory rather than Hive, so the page can be pumped without
/// opening a box.
class _MemorySettingsController extends SettingsController {
  _MemorySettingsController(this._initial);
  final AccordSettings _initial;

  @override
  AccordSettings build() => _initial;

  @override
  void setPushToTalk(bool enabled) =>
      state = state.copyWith(pushToTalk: enabled);

  @override
  void setPushToTalkKey(int usbHidUsage, String label) {
    final trimmed = label.trim();
    state = state.copyWith(
      pushToTalkKey: usbHidUsage,
      pushToTalkKeyLabel: trimmed.isEmpty ? '?' : trimmed,
    );
  }

  @override
  void setScreenShareAudio(bool enabled) =>
      state = state.copyWith(screenShareAudio: enabled);

  @override
  void setVoiceNoiseSuppression(bool enabled) =>
      state = state.copyWith(voiceNoiseSuppression: enabled);

  @override
  void setVoiceEchoCancellation(bool enabled) =>
      state = state.copyWith(voiceEchoCancellation: enabled);

  @override
  void setVoiceAutoGainControl(bool enabled) =>
      state = state.copyWith(voiceAutoGainControl: enabled);

  @override
  void setVoiceHighQualityAudio(bool enabled) =>
      state = state.copyWith(voiceHighQualityAudio: enabled);
}

/// Never joined, so the page renders its disconnected mic-test copy.
class _IdleVoiceController extends VoiceController {
  @override
  VoiceConnection build() => const VoiceConnection();
}

Widget _host(AccordSettings settings) => ProviderScope(
  overrides: [
    settingsControllerProvider.overrideWith(
      () => _MemorySettingsController(settings),
    ),
    voiceControllerProvider.overrideWith(_IdleVoiceController.new),
  ],
  child: MaterialApp(
    theme: buildAppTheme(AppThemePreset.dark),
    home: const VoiceSettingsScreen(),
  ),
);

/// Lays the whole (lazy) list out at once so a `findsNothing` means the control
/// is absent rather than merely unbuilt.
Future<void> _pumpTall(
  WidgetTester tester, {
  AccordSettings settings = const AccordSettings(),
}) async {
  tester.view.physicalSize = const Size(600, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(settings));
  await tester.pump();
}

void main() {
  group('output device picker (#306)', () {
    tearDown(() => debugCanPickAudioOutputDevice = null);

    testWidgets('is offered where the platform can honour the choice', (
      tester,
    ) async {
      debugCanPickAudioOutputDevice = true;
      await _pumpTall(tester);

      expect(find.text('OUTPUT DEVICE'), findsOneWidget);
      expect(find.byKey(const Key('audio-output-dropdown')), findsOneWidget);
    });

    testWidgets('is not offered where the write would be swallowed (iOS)', (
      tester,
    ) async {
      debugCanPickAudioOutputDevice = false;
      await _pumpTall(tester);

      expect(find.text('OUTPUT DEVICE'), findsNothing);
      expect(find.byKey(const Key('audio-output-dropdown')), findsNothing);
      // The rest of the voice stack is untouched — only the one dead control
      // goes, never the feature.
      expect(find.text('INPUT DEVICE'), findsOneWidget);
      expect(find.text('Output volume'), findsOneWidget);
      expect(find.text('CAMERA'), findsOneWidget);
    });
  });

  testWidgets('screen-share quality is its own section, labelled apart from '
      'the camera', (tester) async {
    await tester.pumpWidget(
      _host(const AccordSettings(videoFps: 30, screenShareFps: 60)),
    );
    await tester.pump();

    await tester.scrollUntilVisible(
      find.byKey(const Key('screen-share-motion-switch')),
      300,
    );

    // Both groups are on the page, and every control says which one it belongs
    // to — the old shared "Resolution"/"Frame rate" rows were ambiguous.
    expect(find.text('SCREEN SHARE'), findsOneWidget);
    expect(find.text('Camera resolution'), findsOneWidget);
    expect(find.text('Camera frame rate'), findsOneWidget);
    expect(find.text('Screen share resolution'), findsOneWidget);
    expect(find.text('Screen share frame rate'), findsOneWidget);
    expect(find.byKey(const Key('screen-share-motion-switch')), findsOneWidget);

    // The two frame-rate pickers show their own value, not a shared one.
    final dropdowns = tester
        .widgetList<DropdownButton<int>>(find.byType(DropdownButton<int>))
        .toList();
    expect(dropdowns.map((d) => d.value), containsAll(<int>[30, 60]));
  });

  group('output volume web vs native clamping', () {
    tearDown(() => debugMaxRemoteVolumePercent = null);

    testWidgets('native output volume slider allows up to 200%', (
      tester,
    ) async {
      debugMaxRemoteVolumePercent = 200;
      await _pumpTall(tester, settings: const AccordSettings(outputVolume: 150));

      final sliderFinder = find.descendant(
        of: find.byKey(const Key('output-volume-slider')),
        matching: find.byType(Slider),
      );
      final slider = tester.widget<Slider>(sliderFinder);
      expect(slider.max, 200.0);
      expect(slider.value, 150.0);
      expect(find.text('150%'), findsOneWidget);
    });

    testWidgets('web output volume slider clamps cleanly to 100%', (
      tester,
    ) async {
      debugMaxRemoteVolumePercent = 100;
      await _pumpTall(tester, settings: const AccordSettings(outputVolume: 150));

      final sliderFinder = find.descendant(
        of: find.byKey(const Key('output-volume-slider')),
        matching: find.byType(Slider),
      );
      final slider = tester.widget<Slider>(sliderFinder);
      expect(slider.max, 100.0);
      expect(slider.value, 100.0);
      expect(find.text('150%'), findsNothing);
    });
  });

  group('push-to-talk settings', () {
    testWidgets('switch enables key rebinding and Esc cancels without change', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(const AccordSettings()));
      await tester.pump();

      final changeFinder = find.byKey(const Key('push-to-talk-key-change'));
      expect(tester.widget<TextButton>(changeFinder).onPressed, isNull);

      await tester.tap(find.byKey(const Key('push-to-talk-switch')));
      await tester.pump();
      expect(tester.widget<TextButton>(changeFinder).onPressed, isNotNull);

      // Open capture dialog and cancel with Escape — default label stays.
      await tester.tap(changeFinder);
      await tester.pumpAndSettle();
      expect(find.text('Press the key to use. Esc cancels.'), findsOneWidget);
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.escape,
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.escape,
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.pumpAndSettle();
      expect(
        find.text(AccordSettings.defaultPushToTalkKeyLabel),
        findsOneWidget,
      );

      // Open capture dialog and press V — label updates.
      await tester.tap(changeFinder);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.keyV,
        physicalKey: PhysicalKeyboardKey.keyV,
        character: 'v',
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.keyV,
        physicalKey: PhysicalKeyboardKey.keyV,
      );
      await tester.pumpAndSettle();
      expect(find.text('V'), findsOneWidget);
    });

    test('pushToTalkKeyLabel formats character and named keys cleanly', () {
      const charEvent = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyV,
        logicalKey: LogicalKeyboardKey.keyV,
        character: 'v',
        timeStamp: Duration.zero,
      );
      expect(pushToTalkKeyLabel(charEvent), 'V');

      const spaceEvent = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.space,
        logicalKey: LogicalKeyboardKey.space,
        character: ' ',
        timeStamp: Duration.zero,
      );
      expect(pushToTalkKeyLabel(spaceEvent), 'Space');

      const f9Event = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.f9,
        logicalKey: LogicalKeyboardKey.f9,
        timeStamp: Duration.zero,
      );
      expect(pushToTalkKeyLabel(f9Event), 'F9');
    });
  });

  group('screen-share audio toggle visibility', () {
    tearDown(() => debugCanShareScreenAudio = null);

    testWidgets('is shown and toggles where browser tab audio is supported', (
      tester,
    ) async {
      debugCanShareScreenAudio = true;
      await _pumpTall(tester);

      final toggle = find.byKey(const Key('screen-share-audio-switch'));
      expect(toggle, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    });

    testWidgets('is hidden where screen-share audio is unsupported', (
      tester,
    ) async {
      debugCanShareScreenAudio = false;
      await _pumpTall(tester);

      expect(find.byKey(const Key('screen-share-audio-switch')), findsNothing);
      // Other screen-share controls remain available.
      expect(find.text('SCREEN SHARE'), findsOneWidget);
      expect(
        find.byKey(const Key('screen-share-motion-switch')),
        findsOneWidget,
      );
    });
  });

  group('voice processing & high quality toggles (#480)', () {
    const nsSwitch = Key('noise-suppression-switch');
    const aecSwitch = Key('echo-cancellation-switch');
    const agcSwitch = Key('auto-gain-switch');
    const hqSwitch = Key('high-quality-audio-switch');

    testWidgets('shows defaults and toggles each setting', (tester) async {
      await _pumpTall(tester);

      expect(find.text('VOICE PROCESSING'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byKey(nsSwitch)).value, isTrue);
      expect(
        tester.widget<SwitchListTile>(find.byKey(aecSwitch)).value,
        isTrue,
      );
      expect(
        tester.widget<SwitchListTile>(find.byKey(agcSwitch)).value,
        isTrue,
      );
      expect(
        tester.widget<SwitchListTile>(find.byKey(hqSwitch)).value,
        isFalse,
      );

      await tester.tap(find.byKey(nsSwitch));
      await tester.tap(find.byKey(aecSwitch));
      await tester.tap(find.byKey(agcSwitch));
      await tester.tap(find.byKey(hqSwitch));
      await tester.pump();

      expect(
        tester.widget<SwitchListTile>(find.byKey(nsSwitch)).value,
        isFalse,
      );
      expect(
        tester.widget<SwitchListTile>(find.byKey(aecSwitch)).value,
        isFalse,
      );
      expect(
        tester.widget<SwitchListTile>(find.byKey(agcSwitch)).value,
        isFalse,
      );
      expect(tester.widget<SwitchListTile>(find.byKey(hqSwitch)).value, isTrue);
    });
  });
}
