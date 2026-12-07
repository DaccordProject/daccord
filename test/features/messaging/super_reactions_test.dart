import 'dart:async';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/events/services/accord_event_handler.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channelId = 'c1';
const _selfId = 'u1';

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() =>
      const AccordSettings(notificationsEnabled: false, soundsEnabled: false);
}

class _EventClient extends AccordClient {
  _EventClient()
    : super(
        baseUrl: 'https://accord.example.test',
        httpClient: MockClient((_) async => http.Response('{"data":[]}', 200)),
      );

  final superAdd = StreamController<Map<String, dynamic>>.broadcast();
  final superRemove = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get onSuperReactionAdd => superAdd.stream;

  @override
  Stream<Map<String, dynamic>> get onSuperReactionRemove => superRemove.stream;
}

class _PaneHarness {
  _PaneHarness(
    List<Map<String, dynamic>> seed, {
    this.disableAnimations = false,
    bool failSuperReactions = false,
  }) {
    final responder = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'GET' &&
          request.url.path.endsWith('/channels/$_channelId/messages')) {
        return http.Response(
          jsonEncode(seed.reversed.toList()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (failSuperReactions && request.url.path.contains('/super-reactions/')) {
        return http.Response(
          jsonEncode({
            'error': {'code': 'BAD_REQUEST', 'message': 'Super reactions stay on this server'},
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode({'data': null}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final server = AccordServer.fromBaseUrl('https://accord.example.test');
    client = AccordClient(
      token: 'test-token',
      tokenType: 'Bearer',
      baseUrl: server.baseUrl,
      gatewayUrl: server.gatewayUrl,
      cdnUrl: server.cdnUrl,
      httpClient: responder,
    );
    container = ProviderContainer(
      overrides: [
        accordAuthProvider.overrideWithValue(
          AccordAuthLoggedIn(
            client: client,
            session: AccordSession(
              server: server,
              token: 'test-token',
              userId: _selfId,
              username: 'self',
            ),
          ),
        ),
        settingsControllerProvider.overrideWith(_FakeSettingsController.new),
      ],
    );
  }

  final bool disableAnimations;
  final List<String> requests = [];
  late final AccordClient client;
  late final ProviderContainer container;

  AccordMessagesController get messages =>
      container.read(accordMessagesControllerProvider('', _channelId).notifier);

  Widget get app => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: child!,
      ),
      home: const Scaffold(
        body: MessagePane(channel: null, channelId: _channelId, spaceId: null),
      ),
    ),
  );

  void dispose() => client.dispose();
}

Future<void> _tick(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('applySuperReactionChange', () {
    test('adds, counts, ignores our own echo, and removes', () {
      final added = applySuperReactionChange(
        null,
        '🔥',
        added: true,
        isOwn: true,
      )!;
      expect((added.count, added.me), (1, true));

      // Our own gateway echo after the optimistic add is a no-op.
      expect(
        identical(
          applySuperReactionChange(added, '🔥', added: true, isOwn: true),
          added,
        ),
        isTrue,
      );

      final two = applySuperReactionChange(
        added,
        '🔥',
        added: true,
        isOwn: false,
      )!;
      expect((two.count, two.me), (2, true));

      final one = applySuperReactionChange(
        two,
        '🔥',
        added: false,
        isOwn: true,
      )!;
      expect((one.count, one.me), (1, false));

      // Own remove echo when already removed is a no-op.
      expect(
        identical(
          applySuperReactionChange(one, '🔥', added: false, isOwn: true),
          one,
        ),
        isTrue,
      );

      expect(
        applySuperReactionChange(one, '🔥', added: false, isOwn: false),
        isNull,
      );
    });
  });

  group('AccordMessagesController super reactions', () {
    ProviderContainer makeContainer() {
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('updateMessage preserves super reactions omitted by edit payloads', () {
      final c = makeContainer();
      final notifier =
          c.read(accordMessagesControllerProvider('', _channelId).notifier);
      notifier.state = [
        AccordMessage(
          id: 'm1',
          channelId: _channelId,
          content: 'before',
          superReactions: [AccordSuperReaction(emoji: '🔥', count: 2, me: true)],
        ),
      ];

      notifier.updateMessage(
        AccordMessage(id: 'm1', channelId: _channelId, content: 'after'),
      );

      final updated =
          c.read(accordMessagesControllerProvider('', _channelId))!.single;
      expect(updated.content, 'after');
      expect(updated.superReactions.single.emoji, '🔥');
      expect(updated.superReactions.single.count, 2);
    });

    test('normalizes unicode shortcodes to glyphs so echoes dedup cleanly', () {
      final c = makeContainer();
      final notifier =
          c.read(accordMessagesControllerProvider('', _channelId).notifier);
      notifier.state = [
        AccordMessage(id: 'm1', channelId: _channelId, content: 'hi'),
      ];

      notifier.applySuperReaction('m1', 'hamburger', added: true, isOwn: true);
      notifier.applySuperReaction('m1', '🍔', added: true, isOwn: true);

      final sup = c
          .read(accordMessagesControllerProvider('', _channelId))!
          .single
          .superReactions;
      expect(sup.length, 1);
      expect(sup.single.emoji, '🍔');
      expect(sup.single.count, 1);
    });

    test('gateway super_reaction.add and .remove sync active channel', () async {
      const serverKey = 'self@https://accord.example.test';
      final client = _EventClient();
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
          settingsControllerProvider.overrideWith(_FakeSettingsController.new),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await client.superAdd.close();
        await client.superRemove.close();
        await client.dispose();
      });

      final handler = Provider<void>((ref) {
        final dispose = handleAccordEvents(
          ref,
          client,
          serverKey: serverKey,
          currentUserId: _selfId,
          selfDomain: 'accord.example.test',
          isActive: () => true,
        );
        ref.onDispose(dispose);
      });
      container.read(handler);

      // Keep the auto-dispose message controller alive across async ticks,
      // mirroring a mounted MessagePane watching the channel.
      container.listen(
        accordMessagesControllerProvider(serverKey, _channelId),
        (_, _) {},
      );
      final messages = container.read(
        accordMessagesControllerProvider(serverKey, _channelId).notifier,
      );
      messages.state = [
        AccordMessage(id: 'm1', channelId: _channelId, content: 'hello'),
      ];

      client.superAdd.add({
        'channel_id': _channelId,
        'message_id': 'm1',
        'user_id': 'u2',
        'emoji': '🔥',
      });
      await Future<void>.delayed(Duration.zero);

      var list = container
          .read(accordMessagesControllerProvider(serverKey, _channelId))!
          .single
          .superReactions;
      expect(list.single.emoji, '🔥');
      expect(list.single.count, 1);
      expect(list.single.me, isFalse);

      client.superAdd.add({
        'channel_id': _channelId,
        'message_id': 'm1',
        'user_id': _selfId,
        'emoji': '🔥',
      });
      await Future<void>.delayed(Duration.zero);

      list = container
          .read(accordMessagesControllerProvider(serverKey, _channelId))!
          .single
          .superReactions;
      expect(list.single.count, 2);
      expect(list.single.me, isTrue);

      client.superRemove.add({
        'channel_id': _channelId,
        'message_id': 'm1',
        'user_id': _selfId,
        'emoji': '🔥',
      });
      await Future<void>.delayed(Duration.zero);

      list = container
          .read(accordMessagesControllerProvider(serverKey, _channelId))!
          .single
          .superReactions;
      expect(list.single.count, 1);
      expect(list.single.me, isFalse);
    });
  });

  group('Super reactions UI & reduced motion', () {
    testWidgets('renders super reaction chips and toggles on tap', (
      tester,
    ) async {
      final harness = _PaneHarness([
        {
          'id': 'm1',
          'channel_id': _channelId,
          'author_id': _selfId,
          'content': 'celebrate',
          'timestamp': '2026-01-01T10:00:00Z',
          'reactions': [
            {'emoji': '👍', 'count': 1, 'me': false},
          ],
          'super_reactions': [
            {'emoji': '🔥', 'count': 2, 'me': true},
          ],
        },
      ]);
      addTearDown(harness.dispose);

      await tester.pumpWidget(harness.app);
      await _tick(tester);

      final chip = find.byKey(const ValueKey('super-🔥'));
      expect(chip, findsOneWidget);
      expect(
        find.descendant(of: chip, matching: find.byIcon(Icons.auto_awesome)),
        findsOneWidget,
      );
      expect(find.descendant(of: chip, matching: find.text('2')), findsOneWidget);

      // Tapping our own super reaction removes it via DELETE.
      await tester.tap(chip);
      await _tick(tester);

      expect(
        harness.requests,
        contains(
          'DELETE /api/v1/channels/$_channelId/messages/m1'
          '/super-reactions/${Uri.encodeComponent('🔥')}',
        ),
      );
      expect(find.descendant(of: chip, matching: find.text('1')), findsOneWidget);
    });

    testWidgets('reverts optimistic super reaction and shows error on failure', (
      tester,
    ) async {
      final harness = _PaneHarness(
        [
          {
            'id': 'm1',
            'channel_id': _channelId,
            'author_id': _selfId,
            'content': 'remote space message',
            'timestamp': '2026-01-01T10:00:00Z',
            'super_reactions': [
              {'emoji': '🔥', 'count': 1, 'me': false},
            ],
          },
        ],
        failSuperReactions: true,
      );
      addTearDown(harness.dispose);

      await tester.pumpWidget(harness.app);
      await _tick(tester);

      final chip = find.byKey(const ValueKey('super-🔥'));
      await tester.tap(chip);
      await _tick(tester);

      // Reverted back to count 1 and surfaced the server error.
      expect(find.descendant(of: chip, matching: find.text('1')), findsOneWidget);
      expect(
        find.text('Super reactions stay on this server'),
        findsOneWidget,
      );
    });

    testWidgets('picker toggle switches Add reaction into a super reaction', (
      tester,
    ) async {
      final harness = _PaneHarness([
        {
          'id': 'm1',
          'channel_id': _channelId,
          'author_id': _selfId,
          'content': 'pick a super reaction',
          'timestamp': '2026-01-01T10:00:00Z',
        },
      ]);
      addTearDown(harness.dispose);

      await tester.pumpWidget(harness.app);
      await _tick(tester);

      await tester.tap(find.byTooltip('Add reaction'));
      await _tick(tester);

      // Toggle Super ON inside the emoji picker.
      expect(find.text('Super'), findsOneWidget);
      await tester.tap(find.text('Super'));
      await tester.pump();

      await tester.tap(find.byTooltip('grinning'));
      await _tick(tester);

      expect(
        harness.requests,
        contains(
          'PUT /api/v1/channels/$_channelId/messages/m1'
          '/super-reactions/${Uri.encodeComponent('😀')}',
        ),
      );
      expect(find.byKey(const ValueKey('super-😀')), findsOneWidget);
    });

    testWidgets('context menu Super reaction opens picker with toggle active', (
      tester,
    ) async {
      final harness = _PaneHarness([
        {
          'id': 'm1',
          'channel_id': _channelId,
          'author_id': _selfId,
          'content': 'long press me',
          'timestamp': '2026-01-01T10:00:00Z',
        },
      ]);
      addTearDown(harness.dispose);

      await tester.pumpWidget(harness.app);
      await _tick(tester);

      await tester.longPress(find.byKey(const ValueKey('m1')));
      await _tick(tester);

      expect(find.text('Super reaction'), findsOneWidget);
      await tester.tap(find.text('Super reaction'));
      await _tick(tester);

      expect(find.byTooltip('Super reaction on'), findsOneWidget);
      await tester.tap(find.byTooltip('grinning'));
      await _tick(tester);

      expect(
        harness.requests,
        contains(
          'PUT /api/v1/channels/$_channelId/messages/m1'
          '/super-reactions/${Uri.encodeComponent('😀')}',
        ),
      );
    });

    testWidgets('animates burst ScaleTransition and glow when motion enabled', (
      tester,
    ) async {
      final harness = _PaneHarness(
        [
          {
            'id': 'm1',
            'channel_id': _channelId,
            'author_id': _selfId,
            'content': 'animated',
            'timestamp': '2026-01-01T10:00:00Z',
            'super_reactions': [
              {'emoji': '🔥', 'count': 1, 'me': true},
            ],
          },
        ],
        disableAnimations: false,
      );
      addTearDown(harness.dispose);

      await tester.pumpWidget(harness.app);
      await _tick(tester, frames: 3);

      final chip = find.byKey(const ValueKey('super-🔥'));
      expect(chip, findsOneWidget);
      expect(
        find.descendant(of: chip, matching: find.byType(ScaleTransition)),
        findsOneWidget,
      );
      final container = tester.widget<Container>(
        find.descendant(of: chip, matching: find.byType(Container)).first,
      );
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.boxShadow, isNotEmpty);

      // Let the 600ms burst finish cleanly.
      await _tick(tester, frames: 15);
    });

    testWidgets(
      'respects MediaQuery.disableAnimations by skipping burst ScaleTransition and glow shadow',
      (tester) async {
        final harness = _PaneHarness(
          [
            {
              'id': 'm1',
              'channel_id': _channelId,
              'author_id': _selfId,
              'content': 'reduced motion',
              'timestamp': '2026-01-01T10:00:00Z',
              'super_reactions': [
                {'emoji': '🔥', 'count': 1, 'me': true},
              ],
            },
          ],
          disableAnimations: true,
        );
        addTearDown(harness.dispose);

        await tester.pumpWidget(harness.app);
        await _tick(tester, frames: 3);

        final chip = find.byKey(const ValueKey('super-🔥'));
        expect(chip, findsOneWidget);
        expect(
          find.descendant(of: chip, matching: find.byType(ScaleTransition)),
          findsNothing,
        );
        expect(
          find.descendant(of: chip, matching: find.byIcon(Icons.auto_awesome)),
          findsOneWidget,
        );
        final container = tester.widget<Container>(
          find.descendant(of: chip, matching: find.byType(Container)).first,
        );
        final decoration = container.decoration! as BoxDecoration;
        expect(decoration.boxShadow, isNull);
        expect(decoration.border, isNotNull);

        // Incrementing count under reduced motion stays static without throwing.
        harness.messages.applySuperReaction(
          'm1',
          '🔥',
          added: true,
          isOwn: false,
        );
        await tester.pump();
        expect(
          find.descendant(of: chip, matching: find.text('2')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: chip, matching: find.byType(ScaleTransition)),
          findsNothing,
        );
      },
    );
  });
}
