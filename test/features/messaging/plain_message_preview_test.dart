import 'package:bonfire/features/messaging/utils/message_display.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('drops inline markdown markers', () {
    expect(
      plainMessagePreview('Hello **bold** _italic_ ~~strike~~ `code`'),
      'Hello bold italic strike code',
    );
  });

  test('turns shortcodes into emoji and keeps unknown ones', () {
    expect(plainMessagePreview(':smile: hi :nope_nope:'), '😄 hi :nope_nope:');
  });

  test('flattens headings, quotes, masked links and code fences', () {
    expect(
      plainMessagePreview(
        '# Heading\n> quoted\n[link](https://a.b) ```dart\nx()```',
      ),
      'Heading quoted link x()',
    );
  });

  test('keeps single-line and multi-line spoilers hidden', () {
    expect(plainMessagePreview('look ||secret||'), 'look (spoiler)');
    expect(
      plainMessagePreview('before ||line1\nline2|| after'),
      'before (spoiler) after',
    );
  });
}
