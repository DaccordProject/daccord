import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_space_settings.dart';
import 'package:bonfire/features/spaces/views/accord_webhooks.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _hook({
  String id = 'w1',
  String channel = 'c1',
  String name = 'Sonarr',
  String? avatar,
  String? token,
}) => {
  'id': id,
  'space_id': 's1',
  'channel_id': channel,
  'user_id': 'u-$id',
  'creator_id': 'u-self',
  'name': name,
  'avatar': avatar,
  'token': token ?? 'secret-$id',
  'created_at': '2026-10-22T12:00:00Z',
};

class _Connections extends ConnectionsController {
  @override
  ConnectionsState build() => const ConnectionsState(activeKey: '');
}

class _Channels extends AccordChannelsController {
  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => [
    AccordChannel(id: 'c1', type: 'text', name: 'alerts'),
    AccordChannel(id: 'v1', type: 'voice', name: 'Lounge'),
    AccordChannel(id: 'c2', type: 'announcement', name: 'news'),
  ];
}

class _Spaces extends SpacesController {
  _Spaces(this.spaces);
  final List<AccordSpace> spaces;

  @override
  List<AccordSpace>? build() => spaces;
}

class _Members extends AccordMembersController {
  _Members(this.members);
  final Map<String, AccordMember> members;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) => members;
}

void main() {
  group('webhookChannels', () {
    test('only text and announcement channels accept webhooks', () {
      final channels = [
        AccordChannel(id: 'a', type: 'text'),
        AccordChannel(id: 'b', type: 'voice'),
        AccordChannel(id: 'c', type: 'announcement'),
        AccordChannel(id: 'd', type: 'forum'),
        AccordChannel(id: 'e', type: 'category'),
        AccordChannel(id: 'f', type: 'arcade'),
      ];
      expect(webhookChannels(channels).map((c) => c.id), ['a', 'c']);
    });
  });

  group('webhooks management UI', () {
    late List<http.Request> requests;
    late List<Map<String, dynamic>> hooks;

    Widget buildHost({Widget? home, bool fullScreen = false}) {
      requests = [];
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(
        token: 't',
        tokenType: 'Bearer',
        baseUrl: server.baseUrl,
        gatewayUrl: server.gatewayUrl,
        cdnUrl: server.cdnUrl,
        httpClient: MockClient((request) async {
          requests.add(request);
          final path = request.url.path;
          Object? body;
          if (request.method == 'GET' && path.endsWith('/spaces/s1/webhooks')) {
            body = {'data': hooks};
          } else if (request.method == 'POST' &&
              path.contains('/channels/') &&
              path.endsWith('/webhooks')) {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            final channelId = path.split('/')[path.split('/').length - 2];
            final created = _hook(
              id: 'w2',
              channel: channelId,
              name: payload['name'] as String? ?? 'Webhook',
            );
            hooks = [...hooks, created];
            body = {'data': created};
          } else if (request.method == 'PATCH' && path.contains('/webhooks/')) {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            final id = path.split('/').last;
            hooks = [
              for (final h in hooks)
                if (h['id'] == id)
                  {
                    ...h,
                    if (payload.containsKey('name')) 'name': payload['name'],
                    if (payload.containsKey('channel_id'))
                      'channel_id': payload['channel_id'],
                    if (payload.containsKey('avatar'))
                      'avatar': (payload['avatar'] as String).isEmpty
                          ? null
                          : payload['avatar'],
                  }
                else
                  h,
            ];
            body = {'data': hooks.firstWhere((h) => h['id'] == id)};
          } else if (request.method == 'DELETE') {
            hooks = hooks
                .where((h) => !path.endsWith('/webhooks/${h['id']}'))
                .toList();
            body = {'data': null};
          } else {
            body = {'data': null};
          }
          return http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final loggedIn = AccordAuthLoggedIn(
        client: client,
        session: AccordSession(
          server: server,
          token: 't',
          userId: 'u-self',
          username: 'self',
        ),
      );
      return ProviderScope(
        overrides: [
          accordAuthProvider.overrideWithValue(loggedIn),
          connectionsControllerProvider.overrideWith(_Connections.new),
          accordChannelsControllerProvider(
            '',
            's1',
          ).overrideWith(_Channels.new),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home:
              home ??
              Scaffold(
                body: AccordWebhooksDialog(
                  spaceId: 's1',
                  fullScreen: fullScreen,
                ),
              ),
        ),
      );
    }

    testWidgets(
      'masks webhook URL by default and requires explicit confirmation to reveal or copy',
      (tester) async {
        hooks = [_hook()];
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        await tester.pumpWidget(buildHost());
        await tester.pumpAndSettle();

        expect(find.text('Sonarr'), findsOneWidget);
        expect(find.text('#alerts'), findsOneWidget);

        // Secret token URL must be masked by default — never in the tree.
        expect(
          find.text('https://chat.example/api/v1/webhooks/w1/••••••••'),
          findsOneWidget,
        );
        expect(find.textContaining('secret-w1'), findsNothing);

        // Copy while masked asks for explicit confirmation; Cancel leaves clipboard untouched.
        await tester.tap(find.byKey(const ValueKey('webhook-copy-w1')));
        await tester.pumpAndSettle();
        expect(find.text('Copy secret webhook URL?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(copied, isNull);

        // Confirming copy writes the real URL and shows feedback.
        await tester.tap(find.byKey(const ValueKey('webhook-copy-w1')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Copy URL'));
        await tester.pumpAndSettle();
        expect(copied, 'https://chat.example/api/v1/webhooks/w1/secret-w1');
        expect(
          find.text('Webhook URL copied — keep it secret'),
          findsOneWidget,
        );

        // Explicit reveal requires confirmation, then shows full URL until hidden.
        await tester.tap(find.byKey(const ValueKey('webhook-reveal-w1')));
        await tester.pumpAndSettle();
        expect(find.text('Reveal webhook URL?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Reveal'));
        await tester.pumpAndSettle();
        expect(
          find.text('https://chat.example/api/v1/webhooks/w1/secret-w1'),
          findsOneWidget,
        );

        // Tapping again hides the secret immediately without prompting.
        await tester.tap(find.byKey(const ValueKey('webhook-reveal-w1')));
        await tester.pumpAndSettle();
        expect(find.textContaining('secret-w1'), findsNothing);
        expect(
          find.text('https://chat.example/api/v1/webhooks/w1/••••••••'),
          findsOneWidget,
        );
      },
    );

    testWidgets('creates, renames, moves, and deletes webhooks', (
      tester,
    ) async {
      hooks = [_hook()];

      await tester.pumpWidget(buildHost());
      await tester.pumpAndSettle();

      // Create: voice channel v1 is excluded; text & announcement channels are offered.
      await tester.tap(find.byKey(const Key('webhook-create')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('webhook-channel-v1')), findsNothing);
      await tester.enterText(
        find.byKey(const Key('webhook-name-field')),
        'Build Bot',
      );
      await tester.tap(find.byKey(const ValueKey('webhook-channel-c2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webhook-create-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Build Bot'), findsOneWidget);
      expect(find.text('#news'), findsOneWidget);

      // Rename w1.
      await tester.tap(find.byKey(const ValueKey('webhook-menu-w1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Alerts Hook');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Alerts Hook'), findsOneWidget);

      // Move w1 to announcement channel c2.
      await tester.tap(find.byKey(const ValueKey('webhook-menu-w1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change channel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('webhook-channel-c2')));
      await tester.pumpAndSettle();
      expect(
        requests
            .where((r) => r.method == 'PATCH' && r.url.path.endsWith('/w1'))
            .any((r) => (jsonDecode(r.body) as Map)['channel_id'] == 'c2'),
        isTrue,
      );

      // Delete w1 with confirmation.
      await tester.tap(find.byKey(const ValueKey('webhook-menu-w1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(
        requests.where((r) => r.method == 'DELETE').single.url.path,
        endsWith('/webhooks/w1'),
      );
      expect(find.text('Alerts Hook'), findsNothing);
    });

    testWidgets('renders mobile full-screen layout cleanly on narrow viewport', (
      tester,
    ) async {
      hooks = [_hook()];
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildHost(fullScreen: true));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Sonarr'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('showAccordWebhooks uses Dialog on desktop layout', (
      tester,
    ) async {
      hooks = [_hook()];
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildHost(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAccordWebhooks(context, spaceId: 's1'),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final ctx = tester.element(find.text('Open'));
      final expectDesktop = shouldUseDesktopLayout(ctx);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), expectDesktop ? findsOneWidget : findsNothing);
      expect(find.text('Sonarr'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('space settings manage_webhooks gating', () {
    Widget buildSettings({required List<String> permissions}) {
      final server = AccordServer.fromBaseUrl('https://chat.example');
      final client = AccordClient(
        token: 't',
        tokenType: 'Bearer',
        baseUrl: server.baseUrl,
        gatewayUrl: server.gatewayUrl,
        cdnUrl: server.cdnUrl,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({'data': []}),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(client.dispose);
      final space = AccordSpace(
        id: 's1',
        name: 'Test Space',
        ownerId: 'u-other',
        roles: [
          AccordRole(
            id: 'everyone',
            name: '@everyone',
            position: 0,
            permissions: permissions,
          ),
        ],
      );
      final loggedIn = AccordAuthLoggedIn(
        client: client,
        session: AccordSession(
          server: server,
          token: 't',
          userId: 'u-self',
          username: 'self',
        ),
      );
      return ProviderScope(
        overrides: [
          accordAuthProvider.overrideWithValue(loggedIn),
          connectionsControllerProvider.overrideWith(_Connections.new),
          spacesControllerProvider.overrideWith(() => _Spaces([space])),
          accordChannelsControllerProvider(
            '',
            's1',
          ).overrideWith(_Channels.new),
          accordMembersControllerProvider('', 's1').overrideWith(
            () => _Members({
              'u-self': AccordMember(userId: 'u-self', roles: const []),
            }),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showAccordSpaceSettings(context, spaceId: 's1'),
                child: const Text('Settings'),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('shows Webhooks tile when manage_webhooks is granted', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildSettings(permissions: [AccordPermission.manageWebhooks]),
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Change your nickname'), findsOneWidget);
      expect(find.byKey(const Key('space-settings-webhooks')), findsOneWidget);
    });

    testWidgets('hides Webhooks tile without manage_webhooks', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildSettings(permissions: [AccordPermission.sendMessages]),
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Change your nickname'), findsOneWidget);
      expect(find.byKey(const Key('space-settings-webhooks')), findsNothing);
    });
  });
}
