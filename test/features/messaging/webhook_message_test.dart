import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/messaging/utils/message_display.dart';
import 'package:bonfire/features/messaging/views/message_author_header.dart';
import 'package:bonfire/features/messaging/views/message_pane/message_pane.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _FakeUsersController extends AccordUsersController {
  _FakeUsersController(this.users);
  final Map<String, AccordUser> users;

  @override
  Map<String, AccordUser> build(String serverKey) => users;

  @override
  void ensure(String userId) {}
}

void main() {
  group('webhook message display helpers', () {
    test('accordMessageAuthorName prefers per-message webhook name', () {
      final webhookMsg = AccordMessage(
        id: 'm1',
        channelId: 'c1',
        authorId: 'u-w1',
        webhookId: 'w1',
        webhookAuthorName: 'Sonarr (4K)',
      );
      final user = AccordUser(
        id: 'u-w1',
        username: 'sonarr_default',
        displayName: 'Sonarr',
        bot: true,
      );
      expect(
        accordMessageAuthorName(webhookMsg, user: user),
        'Sonarr (4K)',
      );

      final blankOverride = AccordMessage(
        id: 'm2',
        channelId: 'c1',
        authorId: 'u-w1',
        webhookId: 'w1',
        webhookAuthorName: '   ',
      );
      expect(accordMessageAuthorName(blankOverride, user: user), 'Sonarr');
    });

    test(
      'accordMessageAuthorAvatarUrl allows trusted CDN override and blocks untrusted external URLs',
      () {
        const cdn = 'https://chat.example/cdn';
        final fallbackUser = AccordUser(
          id: 'u-w1',
          username: 'sonarr',
          avatar: '/cdn/avatars/default.png',
        );

        final relativeTrusted = AccordMessage(
          id: 'm1',
          channelId: 'c1',
          authorId: 'u-w1',
          webhookId: 'w1',
          webhookAuthorAvatar: '/cdn/avatars/override.png',
        );
        expect(
          accordMessageAuthorAvatarUrl(
            relativeTrusted,
            user: fallbackUser,
            cdnUrl: cdn,
          ),
          'https://chat.example/cdn/avatars/override.png',
        );

        final offOriginUntrusted = AccordMessage(
          id: 'm2',
          channelId: 'c1',
          authorId: 'u-w1',
          webhookId: 'w1',
          webhookAuthorAvatar: 'https://evil.example/tracker.png',
        );
        expect(
          accordMessageAuthorAvatarUrl(
            offOriginUntrusted,
            user: fallbackUser,
            cdnUrl: cdn,
          ),
          'https://chat.example/cdn/avatars/default.png',
        );

        final fileSchemeBlocked = AccordMessage(
          id: 'm3',
          channelId: 'c1',
          authorId: 'u-w1',
          webhookId: 'w1',
          webhookAuthorAvatar: 'file:///etc/passwd',
        );
        expect(
          accordMessageAuthorAvatarUrl(
            fileSchemeBlocked,
            user: fallbackUser,
            cdnUrl: cdn,
          ),
          'https://chat.example/cdn/avatars/default.png',
        );
      },
    );

    test('accordMessageHasAppBadge detects webhooks and bot users only', () {
      final hookMsg = AccordMessage(
        id: 'm1',
        channelId: 'c1',
        authorId: 'u-w1',
        webhookId: 'w1',
      );
      final plainMsg = AccordMessage(
        id: 'm2',
        channelId: 'c1',
        authorId: 'u-bot',
      );
      final botUser = AccordUser(id: 'u-bot', username: 'helper', bot: true);
      final humanUser = AccordUser(id: 'u-human', username: 'alice');

      expect(accordMessageHasAppBadge(hookMsg), isTrue);
      expect(accordMessageHasAppBadge(plainMsg, user: botUser), isTrue);
      expect(accordMessageHasAppBadge(plainMsg, user: humanUser), isFalse);
    });
  });

  group('APP badge and webhook message rendering', () {
    testWidgets('MessageAuthorHeader shows APP badge only when enabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(AppThemePreset.dark),
          home: const Scaffold(
            body: Column(
              children: [
                MessageAuthorHeader(
                  name: 'Sonarr',
                  time: '12:00',
                  appBadge: true,
                ),
                MessageAuthorHeader(
                  name: 'Alice',
                  time: '12:01',
                  appBadge: false,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('app-badge')), findsOneWidget);
      expect(find.text('APP'), findsOneWidget);
    });

    testWidgets(
      'MessagePane renders per-message webhook names, APP badges, and ungroups distinct webhook names',
      (tester) async {
        final seed = [
          {
            'id': 'm1',
            'channel_id': 'c1',
            'author_id': 'u-human',
            'content': 'human message',
            'timestamp': '2026-10-22T12:00:00Z',
          },
          {
            'id': 'm2',
            'channel_id': 'c1',
            'author_id': 'u-bot',
            'content': 'bot message',
            'timestamp': '2026-10-22T12:01:00Z',
          },
          {
            'id': 'm3',
            'channel_id': 'c1',
            'author_id': 'u-w1',
            'content': 'first webhook message',
            'timestamp': '2026-10-22T12:02:00Z',
            'webhook_id': 'w1',
            'webhook_author': {'name': 'Sonarr (4K)'},
          },
          {
            'id': 'm4',
            'channel_id': 'c1',
            'author_id': 'u-w1',
            'content': 'second webhook message',
            'timestamp': '2026-10-22T12:02:30Z',
            'webhook_id': 'w1',
            'webhook_author': {'name': 'Radarr'},
          },
        ];

        final server = AccordServer.fromBaseUrl('https://accord.example.test');
        final client = AccordClient(
          token: 'test-token',
          tokenType: 'Bearer',
          baseUrl: server.baseUrl,
          gatewayUrl: server.gatewayUrl,
          cdnUrl: server.cdnUrl,
          httpClient: MockClient((request) async {
            if (request.method == 'GET' &&
                request.url.path.endsWith('/channels/c1/messages')) {
              return http.Response(
                jsonEncode(seed.reversed.toList()),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              '[]',
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        addTearDown(client.dispose);

        final users = {
          'u-human': AccordUser(id: 'u-human', username: 'alice'),
          'u-bot': AccordUser(id: 'u-bot', username: 'HelperBot', bot: true),
          'u-w1': AccordUser(id: 'u-w1', username: 'DefaultHook', bot: true),
        };

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accordAuthProvider.overrideWithValue(
                AccordAuthLoggedIn(
                  client: client,
                  session: AccordSession(
                    server: server,
                    token: 'test-token',
                    userId: 'u-human',
                    username: 'alice',
                  ),
                ),
              ),
              settingsControllerProvider.overrideWith(
                _FakeSettingsController.new,
              ),
              accordUsersControllerProvider(
                '',
              ).overrideWith(() => _FakeUsersController(users)),
            ],
            child: MaterialApp(
              theme: buildAppTheme(AppThemePreset.dark),
              home: const Scaffold(
                body: MessagePane(channel: null, channelId: 'c1', spaceId: null),
              ),
            ),
          ),
        );

        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        // Human, bot, and BOTH per-message webhook names appear (m3 & m4 are not grouped).
        expect(find.text('alice'), findsOneWidget);
        expect(find.text('HelperBot'), findsOneWidget);
        expect(find.text('Sonarr (4K)'), findsOneWidget);
        expect(find.text('Radarr'), findsOneWidget);
        expect(find.text('DefaultHook'), findsNothing);

        // Exactly 3 APP badges: HelperBot, Sonarr (4K), Radarr (not alice).
        expect(find.byKey(const Key('app-badge')), findsNWidgets(3));
      },
    );
  });
}
