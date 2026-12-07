import 'dart:io';

import 'package:bonfire/features/profiles/services/profile_store.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/shared/components/app_shell.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  group('withSaturation', () {
    test('returns child untouched at full saturation (>= 1.0)', () {
      const child = SizedBox();
      expect(withSaturation(1.0, child), same(child));
      expect(withSaturation(1.5, child), same(child));
    });

    test('applies Rec. 709 greyscale matrix at 0.0 (and clamps negatives)', () {
      const child = SizedBox();
      const expected = ColorFilter.matrix(<double>[
        0.213, 0.715, 0.072, 0, 0,
        0.213, 0.715, 0.072, 0, 0,
        0.213, 0.715, 0.072, 0, 0,
        0, 0, 0, 1, 0,
      ]);

      final zero = withSaturation(0.0, child);
      expect(zero, isA<ColorFiltered>());
      expect((zero as ColorFiltered).colorFilter, expected);
      expect(zero.child, same(child));

      final negative = withSaturation(-0.5, child);
      expect(negative, isA<ColorFiltered>());
      expect((negative as ColorFiltered).colorFilter, expected);
    });

    test('wraps child in ColorFiltered for intermediate saturation', () {
      const child = SizedBox();
      const s = 0.5;
      const lr = 0.213, lg = 0.715, lb = 0.072;
      final expected = ColorFilter.matrix(<double>[
        lr + (1 - lr) * s, lg - lg * s, lb - lb * s, 0, 0,
        lr - lr * s, lg + (1 - lg) * s, lb - lb * s, 0, 0,
        lr - lr * s, lg - lg * s, lb + (1 - lb) * s, 0, 0,
        0, 0, 0, 1, 0,
      ]);

      final half = withSaturation(s, child);
      expect(half, isA<ColorFiltered>());
      expect((half as ColorFiltered).colorFilter, expected);
    });
  });

  group('buildAppShell', () {
    late Directory temp;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('app-shell-test-');
      Hive.init(temp.path);
      await ProfileStore.bootstrap(temp.path);
    });

    tearDown(() async {
      await Hive.close();
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    Future<MediaQueryData> pumpShell(
      WidgetTester tester, {
      double uiScale = 1.0,
      bool reducedMotion = false,
      double uiSaturation = 1.0,
      double systemTextScale = 1.0,
    }) async {
      tester.platformDispatcher.textScaleFactorTestValue = systemTextScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      late MediaQueryData captured;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            builder: (context, child) => buildAppShell(
              context,
              child,
              uiScale: uiScale,
              reducedMotion: reducedMotion,
              uiSaturation: uiSaturation,
            ),
            home: Builder(
              builder: (context) {
                captured = MediaQuery.of(context);
                return const SizedBox(key: Key('shell-child'));
              },
            ),
          ),
        ),
      );
      await tester.pump();
      return captured;
    }

    testWidgets('applies reducedMotion and composes uiScale with system scale', (
      tester,
    ) async {
      final data = await pumpShell(
        tester,
        uiScale: 1.2,
        reducedMotion: true,
        systemTextScale: 1.25,
      );

      expect(data.disableAnimations, isTrue);
      expect(data.textScaler.scale(10), closeTo(15.0, 0.01));
    });

    testWidgets('clamps combined text scale to [minUiScale, maxEffectiveTextScale]', (
      tester,
    ) async {
      final high = await pumpShell(
        tester,
        uiScale: AccordSettings.maxUiScale,
        systemTextScale: 2.0,
      );
      expect(
        high.textScaler.scale(10),
        closeTo(maxEffectiveTextScale * 10, 0.01),
      );

      final low = await pumpShell(
        tester,
        uiScale: 0.5,
        systemTextScale: 0.5,
      );
      expect(
        low.textScaler.scale(10),
        closeTo(AccordSettings.minUiScale * 10, 0.01),
      );
    });

    testWidgets('omits ColorFiltered at 100% saturation and applies it below', (
      tester,
    ) async {
      final childFinder = find.byKey(const Key('shell-child'));

      await pumpShell(tester, uiSaturation: 1.0);
      expect(
        find.ancestor(of: childFinder, matching: find.byType(ColorFiltered)),
        findsNothing,
      );

      await pumpShell(tester, uiSaturation: 0.4);
      expect(
        find.ancestor(of: childFinder, matching: find.byType(ColorFiltered)),
        findsOneWidget,
      );
    });
  });
}
