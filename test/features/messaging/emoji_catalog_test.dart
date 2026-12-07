import 'package:bonfire/features/messaging/utils/emoji_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the generated emoji catalog', () {
    test('covers the whole unicode set and every category', () {
      expect(kEmojiCatalog.length, greaterThan(1800));
      var groupedTotal = 0;
      for (final category in EmojiCategory.values) {
        final entries = kEmojiByCategory[category]!;
        expect(entries, isNotEmpty, reason: 'no ${category.label} emoji');
        groupedTotal += entries.length;
      }
      expect(groupedTotal, kEmojiCatalog.length);
    });

    test('short names are unique and lower-case', () {
      final seen = <String>{};
      for (final e in kEmojiCatalog) {
        expect(e.char, isNotEmpty);
        expect(e.name, matches(RegExp(r'^[a-z0-9_+-]+$')), reason: e.name);
        expect(seen.add(e.name), isTrue, reason: 'duplicate ${e.name}');
      }
    });

    test('keeps the curated short names', () {
      expect(resolveEmojiGlyph(':joy:'), '😂');
      expect(resolveEmojiGlyph('thumbsup'), '👍');
      expect(resolveEmojiGlyph(':tada:'), '🎉');
      expect(resolveEmojiGlyph(':flag_fr:'), '🇫🇷');
    });

    test('skin tones come in fives and apply to the glyph', () {
      final toned = kEmojiCatalog.where((e) => e.hasTones).toList();
      expect(toned.length, greaterThan(250));
      for (final e in toned) {
        expect(e.tones, hasLength(5), reason: e.name);
      }
      final thumbs = kEmojiCatalog.firstWhere((e) => e.name == 'thumbsup');
      expect(thumbs.withTone(0), '👍');
      expect(thumbs.withTone(1), '👍🏻');
      expect(thumbs.withTone(3), '👍🏽');
      expect(thumbs.withTone(5), '👍🏿');
      expect(thumbs.withTone(-1), '👍');
      expect(thumbs.withTone(9), '👍');
      final joy = kEmojiCatalog.firstWhere((e) => e.name == 'joy');
      expect(joy.hasTones, isFalse);
      expect(joy.withTone(3), '😂');
    });

    test('findEmojiByGlyph resolves base, toned, and VS16 toned glyphs', () {
      expect(findEmojiByGlyph('👍')?.name, 'thumbsup');
      expect(findEmojiByGlyph('👍🏿')?.name, 'thumbsup');
      // Base glyph carries U+FE0F while toned variants omit it.
      expect(findEmojiByGlyph('✌️')?.name, 'victory');
      expect(findEmojiByGlyph('✌🏻')?.name, 'victory');
      expect(findEmojiByGlyph('🖐🏽')?.name, 'hand_with_fingers_splayed');
      expect(findEmojiByGlyph(''), isNull);
      expect(findEmojiByGlyph('not-an-emoji'), isNull);
    });

    test('search matches names and keywords', () {
      expect(kEmojiCatalog.where((e) => e.matches('tears')), isNotEmpty);
      expect(
        kEmojiCatalog.where((e) => e.matches('france')).first.char,
        '🇫🇷',
      );
    });
  });
}
