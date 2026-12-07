import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/spaces/views/accord_search.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Auth extends AccordAuth {
  _Auth(this.initial);
  final AccordAuthLoggedIn initial;

  @override
  AccordAuthState build() => initial;
}

ProviderContainer _makeSearchContainer({
  required Future<http.Response> Function(http.Request request) handler,
}) {
  final session = AccordSession(
    server: AccordServer.fromBaseUrl('https://accord.test'),
    token: 'test',
    userId: 'operator',
    username: 'operator',
  );
  final client = AccordClient(
    baseUrl: session.server.baseUrl,
    httpClient: MockClient(handler),
  );
  final container = ProviderContainer(
    overrides: [
      accordAuthProvider.overrideWith(
        () => _Auth(AccordAuthLoggedIn(client: client, session: session)),
      ),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(client.dispose);
  final connections = container.read(connectionsControllerProvider.notifier);
  connections.register(session);
  connections.setActive(session.key);
  return container;
}

Widget _searchHarness(
  ProviderContainer container,
  ValueChanged<AccordSearchSelection?> onSelected,
) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              onSelected(await showAccordSearch(context, spaceId: 'space'));
            },
            child: const Text('Search'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'selecting a search hit preserves its exact message destination',
    (tester) async {
      final container = _makeSearchContainer(
        handler: (request) async => http.Response(
          jsonEncode({
            'data': request.url.path.contains('/messages/search')
                ? [
                    {
                      'id': 'older-message',
                      'channel_id': 'channel',
                      'author_id': 'author',
                      'content': 'Found message',
                    },
                  ]
                : [],
          }),
          200,
        ),
      );
      AccordSearchSelection? selected;
      await tester.pumpWidget(
        _searchHarness(container, (value) => selected = value),
      );
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Found');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Found message'));
      await tester.pumpAndSettle();
      expect(selected?.channelId, 'channel');
      expect(selected?.messageId, 'older-message');
    },
  );

  testWidgets(
    'resolves structured filters into query params and shows channel and date',
    (tester) async {
      Uri? lastSearchUri;
      final container = _makeSearchContainer(
        handler: (request) async {
          if (request.url.path.endsWith('/spaces/space/members')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'user_id': 'u-alice',
                    'user': {
                      'id': 'u-alice',
                      'username': 'alice',
                      'display_name': 'Alice',
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/spaces/space/channels')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 'ch-general', 'name': 'general', 'type': 'text'},
                ],
              }),
              200,
            );
          }
          if (request.url.path.contains('/messages/search')) {
            lastSearchUri = request.url;
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': 'm-hit',
                    'channel_id': 'ch-general',
                    'author_id': 'u-alice',
                    'content': 'Quarterly roadmap ready',
                    'timestamp': '2026-06-05T14:30:00Z',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'data': []}), 200);
        },
      );

      await tester.pumpWidget(_searchHarness(container, (_) {}));
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'from:@alice in:#general before:2026-10-30 after:2026-10-01 '
        'pinned:true roadmap',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(lastSearchUri, isNotNull);
      expect(lastSearchUri!.queryParameters, {
        'query': 'roadmap',
        'author_id': 'u-alice',
        'channel_id': 'ch-general',
        'before': '2026-10-30',
        'after': '2026-10-01',
        'pinned': 'true',
      });
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('#general'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.textContaining('2026'),
        ),
        findsOneWidget,
      );
      expect(find.text('Quarterly roadmap ready'), findsOneWidget);
    },
  );

  testWidgets('unknown from: and in: filters pass sentinel ids', (
    tester,
  ) async {
    Uri? lastSearchUri;
    final container = _makeSearchContainer(
      handler: (request) async {
        if (request.url.path.contains('/messages/search')) {
          lastSearchUri = request.url;
        }
        return http.Response(jsonEncode({'data': []}), 200);
      },
    );

    await tester.pumpWidget(_searchHarness(container, (_) {}));
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'from:@nobody in:#missing hello',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(lastSearchUri?.queryParameters['author_id'], '-');
    expect(lastSearchUri?.queryParameters['channel_id'], '-');
    expect(lastSearchUri?.queryParameters['query'], 'hello');
  });

  testWidgets('uses fullscreen layout on narrow mobile viewports without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = _makeSearchContainer(
      handler: (request) async {
        if (request.url.path.endsWith('/spaces/space/channels')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'ch-long',
                  'name': 'very-long-channel-name-for-mobile-layout',
                  'type': 'text',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/spaces/space/members')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'user_id': 'u-long',
                  'user': {
                    'id': 'u-long',
                    'username': 'long_username_example',
                    'display_name': 'A Very Long Member Display Name',
                  },
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.contains('/messages/search')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'm-mobile',
                  'channel_id': 'ch-long',
                  'author_id': 'u-long',
                  'content': 'Mobile search hit body',
                  'timestamp': '2026-09-30T14:30:00Z',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': []}), 200);
      },
    );

    await tester.pumpWidget(_searchHarness(container, (_) {}));
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    // Mobile portrait layout renders Dialog.fullscreen with back navigation.
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);

    // Quick-filter chip strip scrolls horizontally on narrow screens;
    // scroll to pinned:true, tap it, and verify results render cleanly.
    final filterScrollable = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('pinned:true'),
      120,
      scrollable: filterScrollable,
    );
    await tester.ensureVisible(find.text('pinned:true'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('pinned:true'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('A Very Long Member Display Name'), findsOneWidget);
    expect(
      find.text('#very-long-channel-name-for-mobile-layout'),
      findsOneWidget,
    );
    expect(find.text('Mobile search hit body'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
