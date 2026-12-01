import 'package:bonfire/features/embed/embed_mode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uri page([String query = '']) =>
      Uri.parse('https://daccord.gg/chat/${query.isEmpty ? '' : '?$query'}');

  group('resolveEmbedMode', () {
    test('an unframed page without a parameter is the full app', () {
      final r = resolveEmbedMode(
        page: page(),
        framed: false,
        remembered: false,
      );
      expect(r.embed, isFalse);
      expect(r.remember, isNull);
    });

    test('a framed page is always embedded, even with embed=0', () {
      expect(
        resolveEmbedMode(page: page(), framed: true, remembered: false).embed,
        isTrue,
      );
      expect(
        resolveEmbedMode(
          page: page('embed=0'),
          framed: true,
          remembered: false,
        ).embed,
        isTrue,
      );
    });

    test('embed=1 opts an unframed tab in and is remembered', () {
      final r = resolveEmbedMode(
        page: page('connect=chat.example.com&embed=1'),
        framed: false,
        remembered: false,
      );
      expect(r.embed, isTrue);
      expect(r.remember, isTrue);
    });

    test(
      'a remembered choice survives a reload that dropped the parameter',
      () {
        final r = resolveEmbedMode(
          page: page('space=1&channel=2'),
          framed: false,
          remembered: true,
        );
        expect(r.embed, isTrue);
        expect(r.remember, isNull);
      },
    );

    test('embed=0 opts back out and clears the remembered choice', () {
      final r = resolveEmbedMode(
        page: page('embed=0'),
        framed: false,
        remembered: true,
      );
      expect(r.embed, isFalse);
      expect(r.remember, isFalse);
    });
  });

  test('embed mode is off off the web', () {
    expect(detectEmbedMode(), isFalse);
  });
}
