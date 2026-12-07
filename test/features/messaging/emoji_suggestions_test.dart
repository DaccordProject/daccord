import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/messaging/controllers/accord_emojis.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _spaceId = 'space';
const _channelId = 'channel';
const _selfId = 'self';

class _FakeSettings extends SettingsController {
  _FakeSettings(this.initial);
  final AccordSettings initial;
  final List<String> addedRecents = [];

  @override
  AccordSettings build() => initial;

  @override
  void setDraft(String serverKey, String channelId, String text) {}

  @override
  void addRecentEmoji(String token) {
    if (token.isEmpty) return;
    addedRecents.add(token);
    state = state.copyWith(
      recentEmoji: [token, ...state.recentEmoji.where((e) => e != token)],
    );
  }
}

Future<({_FakeSettings settings, AccordClient client})> _pumpComposer(
  WidgetTester tester, {
  AccordSettings initialSettings = const AccordSettings(),
  List<AccordEmoji> customEmoji = const [],
}) async {
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(
    token: 'token',
    baseUrl: server.baseUrl,
    httpClient: MockClient((request) async {
      if (request.url.path.endsWith('/messages')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode({'data': {}}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  addTearDown(client.dispose);

  final settings = _FakeSettings(initialSettings);
  final channel = AccordChannel(
    id: _channelId,
    spaceId: _spaceId,
    name: 'general',
  );
  final space = AccordSpace(
    id: _spaceId,
    ownerId: _selfId,
    roles: [
      AccordRole(
        id: 'everyone',
        name: '@everyone',
        position: 0,
        permissions: [AccordPermission.sendMessages],
      ),
    ],
  );
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWithValue(
        AccordAuthLoggedIn(
          client: client,
          session: AccordSession(
            server: server,
            token: 'token',
            userId: _selfId,
            username: 'Self',
          ),
        ),
      ),
      settingsControllerProvider.overrideWith(() => settings),
      spacesControllerProvider.overrideWithValue([space]),
      accordMembersControllerProvider('', _spaceId).overrideWithValue({
        _selfId: AccordMember(userId: _selfId, spaceId: _spaceId),
      }),
      accordEmojisControllerProvider('', _spaceId).overrideWithValue(
        customEmoji,
      ),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(
          body: MessagePane(
            channel: channel,
            channelId: _channelId,
            spaceId: _spaceId,
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return (settings: settings, client: client);
}

void main() {
  group('emojiSuggestionsFor', () {
    test('ranks exact short-name match before prefixes and keywords', () {
      final fire = emojiSuggestionsFor(
        'fire',
        custom: const [],
        cdnUrl: null,
        tone: 0,
      );
      expect(fire, isNotEmpty);
      expect(fire.first.name, 'fire');
      expect(fire.first.char, '🔥');

      final heart = emojiSuggestionsFor(
        'heart',
        custom: const [],
        cdnUrl: null,
        tone: 0,
      );
      expect(heart, isNotEmpty);
      expect(heart.first.name, 'heart');
      expect(heart.first.char, '❤️');
    });

    test('ranks short-name prefixes before keyword matches and caps at 10', () {
      final picks = emojiSuggestionsFor(
        'thu',
        custom: const [],
        cdnUrl: null,
        tone: 0,
      );
      expect(picks, isNotEmpty);
      expect(picks.first.name, startsWith('thu'));
      expect(picks.length, lessThanOrEqualTo(10));
    });

    test('custom space emoji come before unicode ones', () {
      final picks = emojiSuggestionsFor(
        'par',
        custom: [AccordEmoji(id: '1', name: 'party_blob')],
        cdnUrl: 'https://cdn.example',
        tone: 0,
      );
      expect(picks.first.isCustom, isTrue);
      expect(picks.first.composerText, ':party_blob:');
    });

    test('applies the skin tone where the emoji has one', () {
      final picks = emojiSuggestionsFor(
        'thumbsup',
        custom: const [],
        cdnUrl: null,
        tone: 2,
      );
      expect(picks.first.char, '👍🏼');
    });

    test('an empty query suggests nothing', () {
      expect(
        emojiSuggestionsFor('', custom: const [], cdnUrl: null, tone: 0),
        isEmpty,
      );
    });
  });

  group('composer :shortcode: autocomplete', () {
    testWidgets('shows suggestions and inserts toned emoji on Enter', (
      tester,
    ) async {
      final (:settings, client: _) = await _pumpComposer(
        tester,
        initialSettings: const AccordSettings(emojiSkinTone: 3),
      );
      final field = find.byType(TextField).last;
      await tester.tap(field);
      await tester.enterText(field, 'nice :thumbsu');
      await tester.pump();

      expect(find.byKey(const Key('emoji-suggest-popup')), findsOneWidget);
      expect(find.text(':thumbsup:'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(find.byKey(const Key('emoji-suggest-popup')), findsNothing);
      final editable = tester.widget<TextField>(field);
      expect(editable.controller!.text, 'nice 👍🏽 ');
      expect(settings.addedRecents, ['👍🏽']);
    });

    testWidgets('tapping a suggestion inserts it and dismisses the popup', (
      tester,
    ) async {
      await _pumpComposer(tester);
      final field = find.byType(TextField).last;
      await tester.tap(field);
      await tester.enterText(field, ':tada');
      await tester.pump();

      expect(find.byKey(const Key('emoji-suggest-popup')), findsOneWidget);
      await tester.tap(find.text(':tada:'));
      await tester.pump();

      expect(find.byKey(const Key('emoji-suggest-popup')), findsNothing);
      final editable = tester.widget<TextField>(field);
      expect(editable.controller!.text, '🎉 ');
    });

    testWidgets('Escape dismisses the emoji suggestion popup', (tester) async {
      await _pumpComposer(tester);
      final field = find.byType(TextField).last;
      await tester.tap(field);
      await tester.enterText(field, ':joy');
      await tester.pump();

      expect(find.byKey(const Key('emoji-suggest-popup')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(find.byKey(const Key('emoji-suggest-popup')), findsNothing);
      final editable = tester.widget<TextField>(field);
      expect(editable.controller!.text, ':joy');
    });
  });
}
