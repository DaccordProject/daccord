import 'dart:async';
import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/controllers/accord_messages.dart';
import 'package:bonfire/features/messaging/controllers/message_jump.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Auth extends AccordAuth {
  _Auth(this.auth);
  final AccordAuthLoggedIn auth;

  @override
  AccordAuthState build() => auth;

  @override
  AccordClient? clientForKey(String key) =>
      key == auth.session.key ? auth.client : null;
}

class _Settings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

const _channelId = 'ch-jump';

Map<String, dynamic> _msgJson(
  String id, {
  String content = '',
  String channelId = _channelId,
}) => {
  'id': id,
  'channel_id': channelId,
  'author_id': 'u-self',
  'content': content.isEmpty ? 'Message $id' : content,
  'timestamp': '2026-06-05T12:00:00Z',
};

/// Generates a newest-first REST page of [count] messages numbered from
/// [newest] down to `newest - count + 1`.
List<Map<String, dynamic>> _page(int newest, int count) => [
  for (var i = 0; i < count; i++) _msgJson('m-${newest - i}'),
];

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

({ProviderContainer container, AccordClient client, String serverKey})
_makeEnv(
  Future<http.Response> Function(http.Request request) handler, {
  bool listenMessages = true,
}) {
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(
    baseUrl: server.baseUrl,
    httpClient: MockClient(handler),
  );
  final session = AccordSession(
    server: server,
    token: 'test-token',
    userId: 'u-self',
    username: 'self',
  );
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWith(
        () => _Auth(AccordAuthLoggedIn(client: client, session: session)),
      ),
      settingsControllerProvider.overrideWith(_Settings.new),
    ],
  );
  addTearDown(() {
    accordVisibleChannel = null;
    container.dispose();
    client.dispose();
  });
  final connections = container.read(connectionsControllerProvider.notifier);
  connections.register(session);
  connections.setActive(session.key);
  if (listenMessages) {
    final sub = container.listen(
      accordMessagesControllerProvider(session.key, _channelId),
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(sub.close);
  }
  return (container: container, client: client, serverKey: session.key);
}

Finder _highlightedRowFinder(String messageId, Color highlightColor) =>
    find.descendant(
      of: find.byKey(ValueKey(messageId)),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color == highlightColor,
      ),
    );

void main() {
  group('MessageJumpNotifier', () {
    test('requests carry strictly distinct nonces and clear resets state', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(messageJumpProvider), isNull);

      final notifier = container.read(messageJumpProvider.notifier);
      notifier.request('ch-1', 'm-1', serverKey: 'srv-a');
      final first = container.read(messageJumpProvider);
      expect(first?.channelId, 'ch-1');
      expect(first?.messageId, 'm-1');
      expect(first?.serverKey, 'srv-a');

      // Repeating the exact same target still advances the nonce.
      notifier.request('ch-1', 'm-1', serverKey: 'srv-a');
      final second = container.read(messageJumpProvider);
      expect(second, isNotNull);
      expect(second!.nonce, greaterThan(first!.nonce));

      notifier.clear();
      expect(container.read(messageJumpProvider), isNull);
    });
  });

  group('AccordMessagesController.ensureMessageLoaded', () {
    test('returns true immediately when target is already in cache', () async {
      var listCalls = 0;
      final env = _makeEnv((request) async {
        if (request.url.path.endsWith('/messages')) {
          listCalls++;
          return http.Response(jsonEncode(_page(10, 5)), 200);
        }
        return http.Response('{"data":[]}', 200);
      });

      await _waitUntil(
        () =>
            env.container.read(
              accordMessagesControllerProvider(env.serverKey, _channelId),
            ) !=
            null,
      );
      expect(listCalls, 1);

      final ok = await env.container
          .read(
            accordMessagesControllerProvider(
              env.serverKey,
              _channelId,
            ).notifier,
          )
          .ensureMessageLoaded(env.client, 'm-8');

      expect(ok, isTrue);
      expect(listCalls, 1);
    });

    test(
      'waits for in-flight initial load before deciding whether to page',
      () async {
        final initial = Completer<http.Response>();
        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) return initial.future;
          return http.Response('{"data":[]}', 200);
        });

        final future = env.container
            .read(
              accordMessagesControllerProvider(
                env.serverKey,
                _channelId,
              ).notifier,
            )
            .ensureMessageLoaded(env.client, 'm-3');

        initial.complete(http.Response(jsonEncode(_page(5, 5)), 200));
        expect(await future, isTrue);
      },
    );

    test(
      'pages backwards contiguously via before cursor for older messages',
      () async {
        final queries = <Map<String, String>>[];
        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) {
            queries.add(request.url.queryParameters);
            final before = request.url.queryParameters['before'];
            if (before == null) {
              // Full 50-message newest page: m-100 .. m-51.
              return http.Response(jsonEncode(_page(100, 50)), 200);
            }
            if (before == 'm-51') {
              // Second page: m-50 .. m-1.
              return http.Response(jsonEncode(_page(50, 50)), 200);
            }
            return http.Response(jsonEncode(const []), 200);
          }
          return http.Response('{"data":[]}', 200);
        });

        await _waitUntil(
          () =>
              env.container.read(
                accordMessagesControllerProvider(env.serverKey, _channelId),
              ) !=
              null,
        );

        final notifier = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId).notifier,
        );
        final ok = await notifier.ensureMessageLoaded(env.client, 'm-25');

        expect(ok, isTrue);
        expect(notifier.hasMoreNewer, isFalse);
        expect(queries.length, 2);
        expect(queries[1]['before'], 'm-51');
        final messages = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId),
        )!;
        expect(messages.length, 100);
        expect(messages.first.id, 'm-1');
        expect(messages.last.id, 'm-100');
      },
    );

    test(
      'falls back to around window for far-back messages and reloads to present',
      () async {
        final queries = <Map<String, String>>[];
        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) {
            queries.add(request.url.queryParameters);
            final around = request.url.queryParameters['around'];
            final before = request.url.queryParameters['before'];
            if (around == 'm-10') {
              return http.Response(jsonEncode(_page(15, 10)), 200);
            }
            if (before == null) {
              return http.Response(jsonEncode(_page(500, 50)), 200);
            }
            if (before == 'm-451') {
              return http.Response(jsonEncode(_page(450, 50)), 200);
            }
            return http.Response(jsonEncode(const []), 200);
          }
          return http.Response('{"data":[]}', 200);
        });

        await _waitUntil(
          () =>
              env.container.read(
                accordMessagesControllerProvider(env.serverKey, _channelId),
              ) !=
              null,
        );

        final notifier = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId).notifier,
        );
        final ok = await notifier.ensureMessageLoaded(
          env.client,
          'm-10',
          maxOlderPages: 1,
        );

        expect(ok, isTrue);
        expect(notifier.hasMoreNewer, isTrue);
        expect(queries.last['around'], 'm-10');
        final window = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId),
        )!;
        expect(window.any((m) => m.id == 'm-10'), isTrue);

        // Live appends are suppressed while viewing the detached window.
        notifier.addMessage(
          AccordMessage(
            id: 'm-501',
            channelId: _channelId,
            authorId: 'u-self',
            content: 'Live newest',
          ),
        );
        expect(
          env.container
              .read(accordMessagesControllerProvider(env.serverKey, _channelId))!
              .any((m) => m.id == 'm-501'),
          isFalse,
        );

        // Reloading returns to live history and clears hasMoreNewer.
        await notifier.reload(env.client);
        expect(notifier.hasMoreNewer, isFalse);
        expect(
          env.container
              .read(accordMessagesControllerProvider(env.serverKey, _channelId))!
              .last
              .id,
          'm-500',
        );
      },
    );

    test(
      'merges an overlapping around window contiguously without detaching',
      () async {
        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) {
            final around = request.url.queryParameters['around'];
            if (around == 'm-40') {
              // Overlaps m-51..m-55 with initial page m-100..m-51.
              return http.Response(jsonEncode(_page(55, 25)), 200);
            }
            return http.Response(jsonEncode(_page(100, 50)), 200);
          }
          return http.Response('{"data":[]}', 200);
        });

        await _waitUntil(
          () =>
              env.container.read(
                accordMessagesControllerProvider(env.serverKey, _channelId),
              ) !=
              null,
        );

        final notifier = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId).notifier,
        );
        final ok = await notifier.ensureMessageLoaded(
          env.client,
          'm-40',
          maxOlderPages: 0,
        );

        expect(ok, isTrue);
        expect(notifier.hasMoreNewer, isFalse);
        final messages = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId),
        )!;
        expect(messages.first.id, 'm-31');
        expect(messages.last.id, 'm-100');
      },
    );

    test(
      'returns false without corrupting cache when message does not exist',
      () async {
        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) {
            return http.Response(jsonEncode(_page(5, 5)), 200);
          }
          return http.Response('{"data":[]}', 200);
        });

        await _waitUntil(
          () =>
              env.container.read(
                accordMessagesControllerProvider(env.serverKey, _channelId),
              ) !=
              null,
        );

        final notifier = env.container.read(
          accordMessagesControllerProvider(env.serverKey, _channelId).notifier,
        );
        final ok = await notifier.ensureMessageLoaded(env.client, 'm-missing');

        expect(ok, isFalse);
        expect(notifier.hasMoreNewer, isFalse);
        expect(
          env.container
              .read(accordMessagesControllerProvider(env.serverKey, _channelId))!
              .length,
          5,
        );
      },
    );
  });

  group('MessagePane Jump-to-message widget behavior', () {
    testWidgets(
      'loads an older page, scrolls to the target message, highlights it, and clears highlight',
      (tester) async {
        final theme = buildAppTheme(AppThemePreset.dark);
        final highlightColor = theme
            .extension<BonfireThemeExtension>()!
            .primary
            .withValues(alpha: 0.22);

        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) {
            final before = request.url.queryParameters['before'];
            if (before == null) {
              // Full newest page: m-60 .. m-11 (50 messages).
              return http.Response(jsonEncode(_page(60, 50)), 200);
            }
            if (before == 'm-11') {
              // Older page containing the jump target: m-10 .. m-1.
              return http.Response(jsonEncode(_page(10, 10)), 200);
            }
          }
          return http.Response('{"data":[]}', 200);
        }, listenMessages: false);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: env.container,
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: MessagePane(
                  channel: AccordChannel(
                    id: _channelId,
                    name: 'general',
                    type: 'text',
                  ),
                  channelId: _channelId,
                  spaceId: null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Target m-5 is not in the initial 50-message page yet.
        expect(find.byKey(const ValueKey('m-5')), findsNothing);

        // Request jump to the older message.
        env.container
            .read(messageJumpProvider.notifier)
            .request(_channelId, 'm-5', serverKey: env.serverKey);

        // Pump frames for older-page load, scroll stepping, and ensureVisible.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.byKey(const ValueKey('m-5')), findsOneWidget);
        expect(_highlightedRowFinder('m-5', highlightColor), findsOneWidget);

        // Highlight clears automatically after the temporary highlight window.
        await tester.pump(const Duration(milliseconds: 2300));
        expect(_highlightedRowFinder('m-5', highlightColor), findsNothing);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'consumes a jump queued before mounting and shows Jump to present for detached around window',
      (tester) async {
        final theme = buildAppTheme(AppThemePreset.dark);
        final highlightColor = theme
            .extension<BonfireThemeExtension>()!
            .primary
            .withValues(alpha: 0.22);

        final env = _makeEnv((request) async {
          if (request.url.path.endsWith('/messages')) {
            final around = request.url.queryParameters['around'];
            final before = request.url.queryParameters['before'];
            if (around == 'm-ancient') {
              return http.Response(
                jsonEncode([
                  _msgJson('m-ancient-after', content: 'After ancient'),
                  _msgJson('m-ancient', content: 'Ancient target'),
                  _msgJson('m-ancient-before', content: 'Before ancient'),
                ]),
                200,
              );
            }
            if (before == null) {
              return http.Response(jsonEncode(_page(500, 50)), 200);
            }
            final num = int.tryParse(before.replaceFirst('m-', '')) ?? 0;
            if (num > 50) {
              return http.Response(jsonEncode(_page(num - 1, 50)), 200);
            }
          }
          return http.Response('{"data":[]}', 200);
        }, listenMessages: false);

        // Queue jump BEFORE MessagePane mounts (e.g. search hit opening another channel).
        env.container
            .read(messageJumpProvider.notifier)
            .request(_channelId, 'm-ancient', serverKey: env.serverKey);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: env.container,
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: MessagePane(
                  channel: AccordChannel(
                    id: _channelId,
                    name: 'general',
                    type: 'text',
                  ),
                  channelId: _channelId,
                  spaceId: null,
                ),
              ),
            ),
          ),
        );

        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(env.container.read(messageJumpProvider), isNull);
        expect(find.byKey(const ValueKey('m-ancient')), findsOneWidget);
        expect(
          _highlightedRowFinder('m-ancient', highlightColor),
          findsOneWidget,
        );
        expect(find.text('Viewing older messages'), findsOneWidget);
        expect(find.text('Jump to present'), findsOneWidget);

        // Tapping "Jump to present" reloads the latest page and hides the bar.
        await tester.tap(find.text('Jump to present'));
        await tester.pumpAndSettle();

        expect(find.text('Viewing older messages'), findsNothing);
        expect(find.byKey(const ValueKey('m-500')), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}
