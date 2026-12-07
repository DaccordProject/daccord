import 'package:bonfire/shared/components/escape_to_close.dart';
import 'package:bonfire/shared/components/settings_scaffold.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('EscapeToClose pops the pushed page on Escape and ignores other keys', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => const EscapeToClose(
                      child: Scaffold(body: Text('Settings body')),
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Settings body'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pumpAndSettle();
    expect(find.text('Settings body'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Settings body'), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets(
    'SettingsScaffold constrains body width on wide windows and closes on Escape',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const SettingsScaffold(
                        title: 'Voice Settings',
                        body: SizedBox.expand(
                          child: ColoredBox(
                            key: Key('settings-body-box'),
                            color: Colors.transparent,
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Open settings'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();

      final boxSize = tester.getSize(find.byKey(const Key('settings-body-box')));
      expect(boxSize.width, lessThanOrEqualTo(760));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Voice Settings'), findsNothing);
      expect(find.text('Open settings'), findsOneWidget);
    },
  );

  testWidgets('Escape closes an inner dialog before closing the wrapped page', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => EscapeToClose(
                      child: Scaffold(
                        body: Builder(
                          builder: (pageCtx) => ElevatedButton(
                            onPressed: () {
                              showDialog<void>(
                                context: pageCtx,
                                builder: (_) => const AlertDialog(
                                  title: Text('Confirm'),
                                ),
                              );
                            },
                            child: const Text('Show dialog'),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsNothing);
    expect(find.text('Show dialog'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Show dialog'), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });
}
