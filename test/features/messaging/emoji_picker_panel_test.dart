import 'package:bonfire/features/messaging/controllers/accord_emojis.dart';
import 'package:bonfire/features/messaging/views/emoji_picker.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSettings extends SettingsController {
  _FakeSettings(this.initial);
  final AccordSettings initial;
  final List<String> addedRecents = [];
  int? lastSkinTone;

  @override
  AccordSettings build() => initial;

  @override
  void setEmojiSkinTone(int tone) {
    final clamped = tone.clamp(0, 5);
    lastSkinTone = clamped;
    state = state.copyWith(emojiSkinTone: clamped);
  }

  @override
  void addRecentEmoji(String token) {
    if (token.isEmpty) return;
    addedRecents.add(token);
    state = state.copyWith(
      recentEmoji: [token, ...state.recentEmoji.where((e) => e != token)],
    );
  }
}

Widget _host(
  ValueChanged<EmojiPick> onPick, {
  _FakeSettings? settings,
  String? spaceId,
  bool compact = false,
}) {
  final fake = settings ?? _FakeSettings(const AccordSettings());
  return ProviderScope(
    overrides: [
      settingsControllerProvider.overrideWith(() => fake),
      if (spaceId != null)
        accordEmojisControllerProvider('', spaceId).overrideWithValue(const []),
    ],
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: compact ? 360 : 432,
            height: compact ? 420 : 448,
            child: EmojiPickerPanel(
              onPick: onPick,
              spaceId: spaceId,
              compact: compact,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('lists every category with a heading and a rail entry', (
    tester,
  ) async {
    await tester.pumpWidget(_host((_) {}));
    await tester.pump();
    expect(find.text('SMILEYS'), findsOneWidget);
    expect(find.byTooltip('Smileys'), findsOneWidget);
    expect(find.byTooltip('Flags'), findsOneWidget);
    expect(find.text('Pick an emoji'), findsOneWidget);
    expect(find.byKey(const Key('emoji-skin-tone')), findsOneWidget);
  });

  testWidgets('search narrows the grid and Enter picks the exact match first', (
    tester,
  ) async {
    EmojiPick? picked;
    await tester.pumpWidget(_host((p) => picked = p));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('emoji-picker-search')), 'fire');
    await tester.pump();
    expect(find.text('🔥'), findsOneWidget);
    expect(find.text('SMILEYS'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(picked?.name, 'fire');
    expect(picked?.char, '🔥');
    expect(picked?.composerText, '🔥');
  });

  testWidgets('saved skin tone applies to picked glyph and reactionName', (
    tester,
  ) async {
    EmojiPick? picked;
    await tester.pumpWidget(
      _host(
        (p) => picked = p,
        settings: _FakeSettings(const AccordSettings(emojiSkinTone: 5)),
      ),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('emoji-picker-search')),
      'thumbsup',
    );
    await tester.pump();
    await tester.tap(find.text('👍🏿'));
    await tester.pump();
    expect(picked?.char, '👍🏿');
    expect(picked?.reactionName, '👍🏿');
  });

  testWidgets('skin-tone menu updates tone setting and displayed glyphs', (
    tester,
  ) async {
    final settings = _FakeSettings(const AccordSettings());
    await tester.pumpWidget(_host((_) {}, settings: settings));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('emoji-picker-search')),
      'thumbsup',
    );
    await tester.pump();
    expect(find.text('👍'), findsOneWidget);

    await tester.tap(find.byKey(const Key('emoji-skin-tone')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Medium skin tone'));
    await tester.pumpAndSettle();

    expect(settings.lastSkinTone, 3);
    expect(find.text('👍🏽'), findsOneWidget);
  });

  testWidgets('displays recent emojis (including toned VS16) and records picks', (
    tester,
  ) async {
    EmojiPick? picked;
    final settings = _FakeSettings(
      const AccordSettings(recentEmoji: ['✌🏻', '🔥']),
    );
    await tester.pumpWidget(
      _host((p) => picked = p, settings: settings, spaceId: 'space-1'),
    );
    await tester.pump();

    expect(find.text('FREQUENTLY USED'), findsOneWidget);
    expect(find.byTooltip('Frequently used'), findsOneWidget);
    // VS16 base glyph toned variant resolves to its catalog shortname.
    expect(find.byTooltip('victory'), findsOneWidget);

    await tester.tap(find.text('✌🏻'));
    await tester.pump();
    expect(picked?.name, 'victory');
    expect(picked?.char, '✌🏻');
    expect(settings.addedRecents, ['✌🏻']);
  });

  testWidgets('an unknown query shows the empty state', (tester) async {
    await tester.pumpWidget(_host((_) {}));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('emoji-picker-search')),
      'zzqqxx',
    );
    await tester.pump();
    expect(find.text('No emoji match "zzqqxx"'), findsOneWidget);
  });

  testWidgets('mobile viewport opens bottom sheet with touch scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    EmojiPick? result;
    final settings = _FakeSettings(const AccordSettings());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsControllerProvider.overrideWith(() => settings)],
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showAccordEmojiPicker(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('emoji-picker-sheet')), findsOneWidget);
    expect(find.byKey(const Key('emoji-picker-popover')), findsNothing);

    // Touch drag scrolls the continuous emoji grid smoothly.
    final scrollView = find.byType(CustomScrollView);
    expect(scrollView, findsOneWidget);
    await tester.drag(scrollView, const Offset(0, -300));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('Flags'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Flags'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('emoji-picker-search')),
      'rocket',
    );
    await tester.pump();
    await tester.tap(find.text('🚀'));
    await tester.pumpAndSettle();
    expect(result?.name, 'rocket');
    expect(result?.char, '🚀');
  });

  testWidgets('desktop viewport opens anchored popover', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    EmojiPick? result;
    final settings = _FakeSettings(const AccordSettings());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsControllerProvider.overrideWith(() => settings)],
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showAccordEmojiPicker(
                    context,
                    anchor: const Offset(1100, 740),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('emoji-picker-popover')), findsOneWidget);
    expect(find.byKey(const Key('emoji-picker-sheet')), findsNothing);

    await tester.enterText(
      find.byKey(const Key('emoji-picker-search')),
      'tada',
    );
    await tester.pump();
    await tester.tap(find.text('🎉'));
    await tester.pumpAndSettle();
    expect(result?.name, 'tada');
  });
}
