import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/messaging/views/box/accord_embed_box.dart';
import 'package:bonfire/features/messaging/views/box/accord_markdown_box.dart';
import 'package:bonfire/features/messaging/views/box/accord_message_markup.dart';
import 'package:bonfire/features/messaging/views/message_media_gate.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Joins the plain text of every [RichText] paragraph on screen (skipping the
/// chip RichTexts, whose root span is a [WidgetSpan]).
String _paragraphText(WidgetTester tester) {
  final buffer = StringBuffer();
  for (final element in find.byType(RichText).evaluate()) {
    final span = (element.widget as RichText).text;
    if (span is WidgetSpan) continue;
    buffer.write(span.toPlainText());
  }
  return buffer.toString();
}

Widget _host(Widget child, {AppThemePreset preset = AppThemePreset.dark}) =>
    MaterialApp(
      theme: buildAppTheme(preset),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets(
    'renders markdown and a channel chip together; chip is tappable',
    (tester) async {
      String? tapped;
      final markup = accordMarkupSyntaxes(
        AccordMarkupContext(
          channelByName: {
            'general': AccordChannel(id: 'c1', name: 'general', type: 'text'),
          },
        ),
      );

      await tester.pumpWidget(
        _host(
          AccordMarkdownBox(
            content: 'see **bold** in #general now',
            syntaxExtensions: markup,
            elementBuilders: accordMarkupBuilders(
              onTapChannel: (id) => tapped = id,
            ),
          ),
        ),
      );
      await tester.pump();

      // Markdown was applied (asterisks stripped), not shown verbatim.
      final text = _paragraphText(tester);
      expect(text, contains('bold'));
      expect(text, isNot(contains('*')));

      // The channel rendered as a chip pill, and tapping it fires the callback.
      expect(find.text('#general'), findsOneWidget);
      await tester.tap(find.text('#general'));
      await tester.pump();
      expect(tapped, 'c1');
    },
  );

  testWidgets('chips @everyone but leaves email-like @ handles as plain text', (
    tester,
  ) async {
    final markup = accordMarkupSyntaxes(const AccordMarkupContext());

    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: 'mail me at email@host then ping @everyone',
          syntaxExtensions: markup,
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('@everyone'), findsOneWidget);
    expect(_paragraphText(tester), contains('email@host'));
  });

  testWidgets('unresolved #channel stays plain text (no chip)', (tester) async {
    final markup = accordMarkupSyntaxes(const AccordMarkupContext());

    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: 'look at #nowhere please',
          syntaxExtensions: markup,
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('#nowhere'), findsNothing);
    expect(_paragraphText(tester), contains('#nowhere'));
  });

  testWidgets('markdown local image URI is blocked before an image is built', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const AccordMarkdownBox(
          content: '![private](file:///etc/passwd)',
          trustedMediaBaseUrl: 'https://chat.example/cdn',
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MessageMediaGate), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(find.text('private'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('load-external-message-image')),
      findsNothing,
    );
  });

  testWidgets('markdown and embed images require consent off the CDN origin', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Column(
          children: [
            const AccordMarkdownBox(
              content: '![pixel](https://tracker.example/markdown.png)',
              trustedMediaBaseUrl: 'https://chat.example/cdn',
            ),
            AccordEmbedBox(
              embed: AccordEmbed(
                image: {'url': 'https://tracker.example/embed.png'},
              ),
              cdnUrl: 'https://chat.example/cdn',
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(
      find.textContaining('Load external image from tracker.example'),
      findsNWidgets(2),
    );
  });

  for (final preset in [AppThemePreset.dark, AppThemePreset.light]) {
    testWidgets(
      'hidden spoiler differs from pane background and reveals on tap (${preset.name})',
      (tester) async {
        await tester.pumpWidget(
          _host(
            AccordMarkdownBox(
              content: 'look ||secret|| here',
              syntaxExtensions: accordMarkupSyntaxes(
                const AccordMarkupContext(),
              ),
              elementBuilders: accordMarkupBuilders(),
            ),
            preset: preset,
          ),
        );
        await tester.pump();

        Color? boxColor() => tester
            .widgetList<Container>(
              find.ancestor(
                of: find.text('secret'),
                matching: find.byType(Container),
              ),
            )
            .map((c) => (c.decoration as BoxDecoration?)?.color)
            .firstWhere((c) => c != null, orElse: () => null);
        Color? textColor() =>
            tester.widget<Text>(find.text('secret')).style?.color;

        final theme = BonfireThemeExtension.of(
          tester.element(find.text('secret')),
        );
        expect(boxColor(), isNotNull);
        expect(boxColor(), isNot(theme.background));
        expect(boxColor()!.a, greaterThan(0));
        expect(textColor(), Colors.transparent);

        await tester.tap(find.text('secret'));
        await tester.pump();

        expect(boxColor(), Colors.transparent);
        expect(textColor(), theme.dirtyWhite);
      },
    );
  }
}
