import 'package:accordkit/accordkit.dart';
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/test_helpers.dart';

void main() {
  group('AccordProfileExtras', () {
    test('parses full payload and round-trips through toJson', () {
      final extras = AccordProfileExtras.fromJson({
        'user_id': 'u42',
        'pronouns': 'they/them',
        'theme_primary': 0x5865F2,
        'theme_accent': 0xEB459E,
        'note': 'Plays synth',
      });
      expect(extras.userId, 'u42');
      expect(extras.pronouns, 'they/them');
      expect(extras.themePrimary, 0x5865F2);
      expect(extras.themeAccent, 0xEB459E);
      expect(extras.note, 'Plays synth');
      expect(extras.hasTheme, isTrue);
      expect(extras.toJson(), {
        'user_id': 'u42',
        'pronouns': 'they/them',
        'theme_primary': 0x5865F2,
        'theme_accent': 0xEB459E,
        'note': 'Plays synth',
      });
    });

    test('handles nulls, numeric coercion, and omits null note in toJson', () {
      final extras = AccordProfileExtras.fromJson({
        'user_id': 99,
        'pronouns': null,
        'theme_primary': 0x00FF00.toDouble(),
        'theme_accent': null,
      });
      expect(extras.userId, '99');
      expect(extras.pronouns, isNull);
      expect(extras.themePrimary, 0x00FF00);
      expect(extras.themeAccent, isNull);
      expect(extras.note, isNull);
      expect(extras.hasTheme, isTrue);
      expect(extras.toJson().containsKey('note'), isFalse);
    });

    test('rejects out-of-range or non-numeric theme colours', () {
      final extras = AccordProfileExtras.fromJson({
        'user_id': 'u1',
        'theme_primary': -1,
        'theme_accent': 0x1000000,
      });
      expect(extras.themePrimary, isNull);
      expect(extras.themeAccent, isNull);
      expect(extras.hasTheme, isFalse);

      final wrongTypes = AccordProfileExtras.fromJson({
        'user_id': 'u1',
        'theme_primary': '#5865F2',
        'theme_accent': double.nan,
      });
      expect(wrongTypes.themePrimary, isNull);
      expect(wrongTypes.themeAccent, isNull);
      expect(wrongTypes.hasTheme, isFalse);
    });
  });

  group('ProfilesApi', () {
    late List<CapturedRequest> log;
    late AccordRest rest;

    setUp(() {
      log = <CapturedRequest>[];
    });

    test('get fetches and deserializes profile extras with note', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData({
          'user_id': 'u2',
          'pronouns': 'she/her',
          'theme_primary': 0xEB459E,
          'theme_accent': 0x5865F2,
          'note': 'Met at conference',
        }),
      );
      final result = await ProfilesApi(rest).get('u2');
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/users/u2/profile');
      final extras = result.data as AccordProfileExtras;
      expect(extras.userId, 'u2');
      expect(extras.pronouns, 'she/her');
      expect(extras.themePrimary, 0xEB459E);
      expect(extras.themeAccent, 0x5865F2);
      expect(extras.note, 'Met at conference');
    });

    test('getMine requests @me profile', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData({'user_id': 'u1', 'pronouns': 'he/him'}),
      );
      final result = await ProfilesApi(rest).getMine();
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/users/@me/profile');
      expect((result.data as AccordProfileExtras).pronouns, 'he/him');
    });

    test('updateMine patches @me profile and deserializes response', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData({
          'user_id': 'u1',
          'pronouns': 'they/them',
          'theme_primary': 0x5865F2,
          'theme_accent': null,
        }),
      );
      final result = await ProfilesApi(rest).updateMine({
        'pronouns': 'they/them',
        'theme_primary': 0x5865F2,
        'theme_accent': null,
      });
      expect(result.ok, isTrue);
      expect(log.single.method, 'PATCH');
      expect(log.single.url.path, '/api/v1/users/@me/profile');
      expect(log.single.jsonBody, {
        'pronouns': 'they/them',
        'theme_primary': 0x5865F2,
        'theme_accent': null,
      });
      final extras = result.data as AccordProfileExtras;
      expect(extras.themePrimary, 0x5865F2);
      expect(extras.themeAccent, isNull);
    });

    test('listNotes fetches @me notes map', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData({'u2': 'Plays bass', 'u3': 'Designer'}),
      );
      final result = await ProfilesApi(rest).listNotes();
      expect(result.ok, isTrue);
      expect(log.single.method, 'GET');
      expect(log.single.url.path, '/api/v1/users/@me/notes');
      expect(result.data, {'u2': 'Plays bass', 'u3': 'Designer'});
    });

    test('setNote sends PUT with note body', () async {
      rest = mockRest(
        log: log,
        responder: (_) => jsonData({'user_id': 'u2', 'note': 'Bassist'}),
      );
      final result = await ProfilesApi(rest).setNote('u2', 'Bassist');
      expect(result.ok, isTrue);
      expect(log.single.method, 'PUT');
      expect(log.single.url.path, '/api/v1/users/@me/notes/u2');
      expect(log.single.jsonBody, {'note': 'Bassist'});
    });

    test('AccordClient wires profiles endpoint', () async {
      final client = AccordClient(
        token: 'tok',
        baseUrl: 'https://chat.example',
        httpClient: MockClient(
          (_) async => jsonData({'user_id': 'u1', 'pronouns': 'she/they'}),
        ),
      );
      addTearDown(client.dispose);
      final result = await client.profiles.getMine();
      expect(result.ok, isTrue);
      expect((result.data as AccordProfileExtras).pronouns, 'she/they');
    });
  });
}
