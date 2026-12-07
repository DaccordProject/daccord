import 'package:bonfire/features/messaging/utils/message_timestamp.dart';
import 'package:bonfire/features/messaging/views/box/accord_message_markup.dart';
import 'package:dart_markdown/dart_markdown.dart' as md;
import 'package:flutter_test/flutter_test.dart';

List<md.Node> _parse(String text) => md.Markdown(
  enableHtmlBlock: false,
  enableRawHtml: false,
  extensions: accordMarkupSyntaxes(),
).parse(text);

void main() {
  final now = DateTime.utc(2026, 10, 22, 12);

  group('messageTimestampPattern', () {
    test('matches bare, negative, and all supported styles', () {
      final bare = messageTimestampPattern.firstMatch('<t:1792660000>');
      expect(bare?[1], '1792660000');
      expect(bare?[2], isNull);

      final negative = messageTimestampPattern.firstMatch('<t:-86400:d>');
      expect(negative?[1], '-86400');
      expect(negative?[2], 'd');

      for (final style in messageTimestampStyles) {
        final match = messageTimestampPattern.firstMatch('<t:1792660000:$style>');
        expect(match?[1], '1792660000', reason: 'style $style');
        expect(match?[2], style, reason: 'style $style');
      }
    });

    test('rejects unknown styles, non-numbers, and oversized digit counts', () {
      for (final bad in [
        '<t:1792660000:x>',
        '<t:1792660000:r>',
        '<t:1792660000:>',
        '<t:abc>',
        '<t:1.5>',
        '<t:>',
        '<t:10000000000000>',
      ]) {
        expect(messageTimestampPattern.hasMatch(bad), isFalse, reason: bad);
      }
    });
  });

  group('messageTimestampInstant', () {
    test('converts zero, positive, and negative seconds to UTC DateTime', () {
      expect(
        messageTimestampInstant('0'),
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
      expect(
        messageTimestampInstant('1792660000'),
        DateTime.fromMillisecondsSinceEpoch(1792660000 * 1000, isUtc: true),
      );
      expect(
        messageTimestampInstant('-86400'),
        DateTime.fromMillisecondsSinceEpoch(-86400 * 1000, isUtc: true),
      );
    });

    test('refuses out-of-range and unparseable values', () {
      expect(messageTimestampInstant('9999999999999'), isNull);
      expect(messageTimestampInstant('-9999999999999'), isNull);
      expect(messageTimestampInstant('8640000000000'), isNull);
      expect(messageTimestampInstant('abc'), isNull);
      expect(messageTimestampInstant(''), isNull);
    });

    test('valid near-boundary instant converts toLocal without throwing', () {
      final instant = messageTimestampInstant('8639999900000');
      expect(instant, isNotNull);
      expect(() => instant!.toLocal(), returnsNormally);
    });
  });

  group('formatTimestampSeconds', () {
    test('inserts seconds after minutes in 12h and 24h strings', () {
      final at = DateTime(2026, 10, 22, 9, 5, 7);
      expect(formatTimestampSeconds('9:05 AM', at), '9:05:07 AM');
      expect(formatTimestampSeconds('09:05', at), '09:05:07');

      final midnight = DateTime(2026, 10, 22, 0, 0, 0);
      expect(formatTimestampSeconds('12:00 AM', midnight), '12:00:00 AM');
      expect(formatTimestampSeconds('00:00', midnight), '00:00:00');
    });

    test('returns formattedTime unchanged when no :MM segment exists', () {
      final at = DateTime(2026, 10, 22, 9, 5, 7);
      expect(formatTimestampSeconds('09 h 05', at), '09 h 05');
    });
  });

  group('relativeTimeLabel', () {
    test('near times read as a few seconds', () {
      expect(relativeTimeLabel(now, now), 'in a few seconds');
      expect(
        relativeTimeLabel(now.add(const Duration(seconds: 10)), now),
        'in a few seconds',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(seconds: 10)), now),
        'a few seconds ago',
      );
    });

    test('formats singular and plural units for past and future', () {
      expect(
        relativeTimeLabel(now.add(const Duration(minutes: 1)), now),
        'in a minute',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(minutes: 1)), now),
        'a minute ago',
      );
      expect(
        relativeTimeLabel(now.add(const Duration(minutes: 5)), now),
        'in 5 minutes',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(hours: 1)), now),
        'an hour ago',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(hours: 3)), now),
        '3 hours ago',
      );
      expect(
        relativeTimeLabel(now.add(const Duration(days: 1)), now),
        'in a day',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(days: 10)), now),
        '10 days ago',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(days: 30)), now),
        'a month ago',
      );
      expect(
        relativeTimeLabel(now.add(const Duration(days: 90)), now),
        'in 3 months',
      );
      expect(
        relativeTimeLabel(now.add(const Duration(days: 400)), now),
        'in a year',
      );
      expect(
        relativeTimeLabel(now.subtract(const Duration(days: 800)), now),
        '2 years ago',
      );
    });
  });

  test('relative timestamps refresh faster when close', () {
    expect(
      relativeTimeRefresh(now.add(const Duration(seconds: 20)), now),
      const Duration(seconds: 5),
    );
    expect(
      relativeTimeRefresh(now.add(const Duration(minutes: 20)), now),
      const Duration(seconds: 30),
    );
    expect(
      relativeTimeRefresh(now.add(const Duration(days: 2)), now),
      const Duration(minutes: 5),
    );
  });

  group('markdown parser extensions', () {
    test('parses -# subtext as a block interrupting a paragraph', () {
      final nodes = _parse('main line\n-# fine **print**');
      expect(nodes, hasLength(2));

      final paragraph = nodes[0] as md.BlockElement;
      expect(paragraph.type, 'paragraph');
      expect(paragraph.textContent, 'main line');

      final subtext = nodes[1] as md.BlockElement;
      expect(subtext.type, 'accordSubtext');
      expect(subtext.children.any((c) => c is md.InlineElement && c.type == 'strongEmphasis'), isTrue);
      expect(subtext.textContent, 'fine print');
    });

    test('leaves non-subtext -# lines as paragraphs or code blocks', () {
      for (final sample in ['-#', '-#   ', '-#nospace']) {
        final nodes = _parse(sample);
        expect(nodes.single, isA<md.BlockElement>());
        expect((nodes.single as md.BlockElement).type, 'paragraph', reason: sample);
      }

      final indented = _parse('    -# code');
      expect((indented.single as md.BlockElement).type, 'indentedCodeBlock');
    });

    test('parses valid <t:...> tokens and leaves invalid/code tokens literal', () {
      final nodes = _parse(
        'at <t:1792660000> or <t:1792660000:R> bad <t:9999999999999> `<t:1792660000>`',
      );
      final paragraph = nodes.single as md.BlockElement;
      final timestamps = paragraph.children
          .whereType<md.InlineElement>()
          .where((e) => e.type == 'accordTimestamp')
          .toList();
      expect(timestamps, hasLength(2));
      expect(timestamps[0].attributes, {'seconds': '1792660000', 'style': 'f'});
      expect(timestamps[1].attributes, {'seconds': '1792660000', 'style': 'R'});
      expect(paragraph.textContent, contains('<t:9999999999999>'));

      final codeSpans = paragraph.children
          .whereType<md.InlineElement>()
          .where((e) => e.type == 'codeSpan')
          .toList();
      expect(codeSpans, hasLength(1));
      expect(codeSpans.single.textContent, '<t:1792660000>');
    });
  });
}
