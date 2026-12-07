import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/features/voice/views/screen_share_picker.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemorySettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();

  @override
  void setScreenShareResolution(int index) =>
      state = state.copyWith(screenShareResolution: index);

  @override
  void setScreenShareFps(int fps) =>
      state = state.copyWith(screenShareFps: fps);

  @override
  void setScreenShareAudio(bool enabled) =>
      state = state.copyWith(screenShareAudio: enabled);
}

Widget _host(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(body: child),
      ),
    );

void main() {
  tearDown(() => debugCanShareScreenAudio = null);

  testWidgets('picks resolution (480p-4K) and frame rate on desktop layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [settingsControllerProvider.overrideWith(_MemorySettings.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_host(container, const ShareQualityRow()));

    for (final label in ['480p', '720p', '1080p', '1440p', '2160p']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final fps in ['15', '30', '60']) {
      expect(find.text(fps), findsOneWidget);
    }

    await tester.tap(find.text('480p'));
    await tester.tap(find.text('30'));
    await tester.pump();
    var s = container.read(settingsControllerProvider);
    expect(s.screenShareDimensions, (854, 480));
    expect(s.screenShareFps, 30);

    await tester.tap(find.text('2160p'));
    await tester.tap(find.text('60'));
    await tester.pump();
    s = container.read(settingsControllerProvider);
    expect(s.screenShareDimensions, (3840, 2160));
    expect(s.screenShareFps, 60);
    expect(s.screenShareBitrate, 16000000);
  });

  testWidgets('adapts cleanly on narrow mobile layout without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [settingsControllerProvider.overrideWith(_MemorySettings.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _host(
        container,
        const Padding(padding: EdgeInsets.all(16), child: ShareQualityRow()),
      ),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('480p'));
    await tester.tap(find.text('15'));
    await tester.pump();

    final s = container.read(settingsControllerProvider);
    expect(s.screenShareDimensions, (854, 480));
    expect(s.screenShareFps, 15);
  });

  testWidgets('surfaces share-audio toggle only when supported by platform', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [settingsControllerProvider.overrideWith(_MemorySettings.new)],
    );
    addTearDown(container.dispose);

    debugCanShareScreenAudio = false;
    await tester.pumpWidget(_host(container, const ShareQualityRow()));
    expect(find.byKey(const Key('share-audio-switch')), findsNothing);

    debugCanShareScreenAudio = true;
    await tester.pumpWidget(
      _host(container, const ShareQualityRow(key: ValueKey('web'))),
    );
    final toggle = find.byKey(const Key('share-audio-switch'));
    expect(toggle, findsOneWidget);
    expect(container.read(settingsControllerProvider).screenShareAudio, isTrue);

    await tester.tap(toggle);
    await tester.pump();
    expect(
      container.read(settingsControllerProvider).screenShareAudio,
      isFalse,
    );
  });

  for (final desktop in [true, false]) {
    testWidgets(
      'showScreenShareQualityPicker confirms/cancels on ${desktop ? 'desktop dialog' : 'mobile sheet'}',
      (tester) async {
        tester.view.physicalSize = desktop
            ? const Size(1280, 800)
            : const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        debugCanShareScreenAudio = desktop;

        final container = ProviderContainer(
          overrides: [
            settingsControllerProvider.overrideWith(_MemorySettings.new),
          ],
        );
        addTearDown(container.dispose);

        bool? result;
        await tester.pumpWidget(
          _host(
            container,
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showScreenShareQualityPicker(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );

        final expectedDialog = shouldUseDesktopLayout(
          tester.element(find.text('Open')),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('Screen share quality'), findsOneWidget);
        expect(
          find.byType(Dialog),
          expectedDialog ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const Key('share-audio-switch')),
          desktop ? findsOneWidget : findsNothing,
        );

        await tester.tap(find.text('480p'));
        await tester.pump();
        await tester.tap(find.text('Share'));
        await tester.pumpAndSettle();

        expect(result, isTrue);
        expect(
          container.read(settingsControllerProvider).screenShareDimensions,
          (854, 480),
        );

        // Cancel returns false.
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(result, isFalse);
      },
    );
  }
}
