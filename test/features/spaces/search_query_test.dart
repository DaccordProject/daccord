import 'package:bonfire/features/spaces/utils/search_query.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSearchQuery', () {
    test('plain text has no filters', () {
      final q = parseSearchQuery('hello world');
      expect(q.text, 'hello world');
      expect(q.hasFilters, isFalse);
      expect(q.isEmpty, isFalse);
    });

    test('empty and whitespace-only input is empty', () {
      final q = parseSearchQuery('   \t\n  ');
      expect(q.text, isEmpty);
      expect(q.hasFilters, isFalse);
      expect(q.isEmpty, isTrue);
    });

    test('parses from:, in:, before:, after:, and pinned: together', () {
      final q = parseSearchQuery(
        'from:@alice in:#general before:2026-10-30 after:2026-10-01 '
        'pinned:true launch plan',
      );
      expect(q.text, 'launch plan');
      expect(q.from, 'alice');
      expect(q.inChannel, 'general');
      expect(q.before, '2026-10-30');
      expect(q.after, '2026-10-01');
      expect(q.pinned, isTrue);
      expect(q.hasFilters, isTrue);
      expect(q.isEmpty, isFalse);
    });

    test('accepts from: and in: without @ and # prefixes', () {
      final q = parseSearchQuery('from:bob in:random');
      expect(q.from, 'bob');
      expect(q.inChannel, 'random');
      expect(q.text, isEmpty);
      expect(q.hasFilters, isTrue);
      expect(q.isEmpty, isFalse);
    });

    test('matches filter keys and pinned booleans case-insensitively', () {
      final q = parseSearchQuery(
        'FROM:@Alice In:#Announcements BEFORE:2026-05-01 AFTER:2026-04-01 '
        'PINNED:FALSE',
      );
      expect(q.from, 'Alice');
      expect(q.inChannel, 'Announcements');
      expect(q.before, '2026-05-01');
      expect(q.after, '2026-04-01');
      expect(q.pinned, isFalse);
      expect(q.text, isEmpty);
    });

    test('leaves malformed filters, times, URLs, and unknown keys in text', () {
      final q = parseSearchQuery(
        'meet at 10:30 before:tomorrow pinned:maybe has:image '
        'https://daccord.gg/open',
      );
      expect(
        q.text,
        'meet at 10:30 before:tomorrow pinned:maybe has:image '
        'https://daccord.gg/open',
      );
      expect(q.hasFilters, isFalse);
    });

    test('validates calendar dates on before: and after:', () {
      final invalid = parseSearchQuery(
        'before:2026-02-30 after:2026-13-01 before:2026-02-29',
      );
      expect(invalid.before, isNull);
      expect(invalid.after, isNull);
      expect(
        invalid.text,
        'before:2026-02-30 after:2026-13-01 before:2026-02-29',
      );
      expect(invalid.hasFilters, isFalse);

      final leap = parseSearchQuery('before:2024-02-29 after:2024-02-28');
      expect(leap.before, '2024-02-29');
      expect(leap.after, '2024-02-28');
      expect(leap.text, isEmpty);
    });

    test('leaves trailing colons and bare @/# prefixes in text', () {
      final q = parseSearchQuery('from: from:@ in: in:# before: pinned:');
      expect(q.text, 'from: from:@ in: in:# before: pinned:');
      expect(q.hasFilters, isFalse);
    });

    test('keeps the last valid occurrence when a filter key repeats', () {
      final q = parseSearchQuery(
        'from:@first from:@second in:#old in:#new pinned:false pinned:true',
      );
      expect(q.from, 'second');
      expect(q.inChannel, 'new');
      expect(q.pinned, isTrue);
      expect(q.text, isEmpty);
    });
  });
}
