import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/messaging/views/box/accord_embed_box.dart';
import 'package:bonfire/features/messaging/views/box/accord_markdown_box.dart';
import 'package:bonfire/features/messaging/views/box/accord_message_markup.dart';
import 'package:bonfire/features/messaging/views/message_media_gate.dart';
import 'package:bonfire/shared/utils/in_app_links.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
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

  testWidgets('a bare daccord://navigate link renders as a clickable link', (
    tester,
  ) async {
    final opened = <Uri>[];
    void record(Uri uri) => opened.add(uri);
    InAppLinks.register(record);
    addTearDown(() => InAppLinks.unregister(record));

    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: 'see daccord://navigate/1/2?msg=3. now',
          syntaxExtensions: accordMarkupSyntaxes(),
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    TapGestureRecognizer? recognizer;
    String? linkedText;
    for (final element in find.byType(RichText).evaluate()) {
      (element.widget as RichText).text.visitChildren((span) {
        if (span is TextSpan &&
            (span.text ?? '').contains('daccord://navigate/1/2?msg=3') &&
            span.recognizer is TapGestureRecognizer) {
          linkedText = span.text;
          recognizer = span.recognizer! as TapGestureRecognizer;
          return false;
        }
        return true;
      });
    }
    expect(linkedText, 'daccord://navigate/1/2?msg=3');
    expect(recognizer, isNotNull);
    recognizer!.onTap?.call();
    await tester.pump();
    expect(opened.map((u) => u.toString()), ['daccord://navigate/1/2?msg=3']);
  });

  testWidgets('non-navigate daccord:// links stay plain text (not autolinked)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: 'see daccord://invite/abc@chat.example now',
          syntaxExtensions: accordMarkupSyntaxes(),
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    var linked = false;
    for (final element in find.byType(RichText).evaluate()) {
      (element.widget as RichText).text.visitChildren((span) {
        if (span is TextSpan &&
            (span.text ?? '').contains('daccord://invite/') &&
            span.recognizer != null) {
          linked = true;
          return false;
        }
        return true;
      });
    }
    expect(linked, isFalse);
  });

  testWidgets('a -# line renders as smaller, dimmed subtext', (tester) async {
    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: 'main line\n-# fine **print**',
          syntaxExtensions: accordMarkupSyntaxes(),
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    final text = _paragraphText(tester);
    expect(text, contains('main line'));
    expect(text, contains('fine print'));
    expect(text, isNot(contains('-#')));
    expect(text, isNot(contains('*')));

    TextStyle? styleOf(String needle) {
      for (final element in find.byType(RichText).evaluate()) {
        final span = (element.widget as RichText).text;
        TextStyle? found;
        span.visitChildren((child) {
          if (child is TextSpan &&
              (child.text ?? '').contains(needle) &&
              child.style != null) {
            found = child.style;
            return false;
          }
          return true;
        });
        if (found != null) return found;
        if (span is TextSpan && (span.text ?? '').contains(needle)) {
          return span.style;
        }
      }
      return null;
    }

    final mainStyle = styleOf('main line');
    final subStyle = styleOf('fine');
    expect(mainStyle?.fontSize, isNotNull);
    expect(subStyle?.fontSize, isNotNull);
    expect(subStyle!.fontSize!, lessThan(mainStyle!.fontSize!));
    expect(subStyle.color?.a, lessThan(mainStyle.color?.a ?? 1.0));
  });

  testWidgets('non-subtext -# variants stay literal text', (tester) async {
    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: '-#nospace\n\n-#',
          syntaxExtensions: accordMarkupSyntaxes(),
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    final text = _paragraphText(tester);
    expect(text, contains('-#nospace'));
    expect(text, contains('-#'));
  });

  testWidgets('renders all <t:…> timestamp styles and tooltip in local time', (
    tester,
  ) async {
    const seconds = 1792660007;
    final local = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toLocal();
    const l10n = DefaultMaterialLocalizations();
    final time12 = l10n.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    final ss = local.second.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final timeWithSeconds = time12.replaceFirst(':$mm', ':$mm:$ss');
    final compactDate = l10n.formatCompactDate(local);
    final shortDate = l10n.formatShortDate(local);
    final fullDate = l10n.formatFullDate(local);

    final expectedByStyle = <String, String>{
      '': '$shortDate $time12',
      ':t': time12,
      ':T': timeWithSeconds,
      ':d': compactDate,
      ':D': shortDate,
      ':f': '$shortDate $time12',
      ':F': '$fullDate $time12',
    };

    for (final entry in expectedByStyle.entries) {
      await tester.pumpWidget(
        _host(
          AccordMarkdownBox(
            content: 'when <t:$seconds${entry.key}>',
            syntaxExtensions: accordMarkupSyntaxes(),
            elementBuilders: accordMarkupBuilders(),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('<t:'), findsNothing, reason: entry.key);
      expect(find.text(entry.value), findsOneWidget, reason: entry.key);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, '$fullDate $time12', reason: entry.key);
    }
  });

  testWidgets('timestamp respects alwaysUse24HourFormat from MediaQuery', (
    tester,
  ) async {
    const seconds = 1792660000;
    final local = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toLocal();
    const l10n = DefaultMaterialLocalizations();
    final time24 = l10n.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: true,
    );

    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
            child: AccordMarkdownBox(
              content: '<t:$seconds:t>',
              syntaxExtensions: accordMarkupSyntaxes(),
              elementBuilders: accordMarkupBuilders(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(time24), findsOneWidget);
  });

  testWidgets('<t:…:R> renders relative text and refreshes via timer', (
    tester,
  ) async {
    final nearSeconds =
        DateTime.now().add(const Duration(seconds: 20)).millisecondsSinceEpoch ~/
        1000;
    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content: 'soon <t:$nearSeconds:R>',
          syntaxExtensions: accordMarkupSyntaxes(),
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('in a few seconds'), findsOneWidget);

    // Advance past the 5s refresh timer without hanging on infinite settle.
    await tester.pump(const Duration(seconds: 5));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Text &&
            ((w.data ?? '').startsWith('in ') ||
                (w.data ?? '').endsWith(' ago')),
      ),
      findsOneWidget,
    );

    // Unmounting cancels the active timer cleanly.
    await tester.pumpWidget(_host(const SizedBox.shrink()));
    await tester.pump();
  });

  testWidgets('invalid and out-of-range timestamps stay literal text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        AccordMarkdownBox(
          content:
              'bad <t:9999999999999> <t:-9999999999999> <t:1792660000:x> <t:abc>',
          syntaxExtensions: accordMarkupSyntaxes(),
          elementBuilders: accordMarkupBuilders(),
        ),
      ),
    );
    await tester.pump();

    final text = _paragraphText(tester);
    expect(text, contains('<t:9999999999999>'));
    expect(text, contains('<t:-9999999999999>'));
    expect(text, contains('<t:1792660000:x>'));
    expect(text, contains('<t:abc>'));
    expect(find.byType(Tooltip), findsNothing);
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
