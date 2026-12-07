import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/views/accord_member_popout.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_ban_list.dart';
import 'package:bonfire/features/spaces/views/accord_reports.dart';
import 'package:bonfire/features/spaces/views/accord_space_settings.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/user/controllers/blocked_users.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeBlockedUsers extends BlockedUsersController {
  @override
  Set<String> build(String serverKey) => const {};
}

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _FakeChannels extends AccordChannelsController {
  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => const [];
}

class _FakeMembers extends AccordMembersController {
  _FakeMembers(Map<String, AccordMember> initial)
    : _initial = Map<String, AccordMember>.of(initial);
  final Map<String, AccordMember> _initial;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      Map<String, AccordMember>.of(_initial);
}

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('Space settings moderation permission gating (#425)', () {
    Future<void> openSpaceSettings(
      WidgetTester tester, {
      required List<String> permissions,
    }) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final server = AccordServer.fromBaseUrl('https://accord.example.test');
      final client = AccordClient(token: 't', baseUrl: server.baseUrl);
      addTearDown(client.dispose);

      final space = AccordSpace(
        id: 's1',
        name: 'Test Space',
        ownerId: 'owner-1',
        roles: [
          AccordRole(
            id: 'everyone',
            name: '@everyone',
            position: 0,
            permissions: permissions,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWithValue(
              AccordAuthLoggedIn(
                client: client,
                session: AccordSession(
                  server: server,
                  token: 't',
                  userId: 'member-1',
                  username: 'member',
                ),
              ),
            ),
            settingsControllerProvider.overrideWith(_FakeSettings.new),
            spacesControllerProvider.overrideWithValue([space]),
            accordMembersControllerProvider('', 's1').overrideWith(
              () => _FakeMembers({
                'member-1': AccordMember(userId: 'member-1', spaceId: 's1'),
              }),
            ),
            accordChannelsControllerProvider(
              '',
              's1',
            ).overrideWith(_FakeChannels.new),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      showAccordSpaceSettings(context, spaceId: 's1'),
                  child: const Text('Open settings'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
    }

    testWidgets('ban_members-only role sees Banned members but not Reports', (
      tester,
    ) async {
      await openSpaceSettings(
        tester,
        permissions: const [AccordPermission.banMembers],
      );

      expect(find.text('Banned members'), findsOneWidget);
      expect(find.text('Reports'), findsNothing);
    });

    testWidgets(
      'moderate_members-only role sees Reports but not Banned members',
      (tester) async {
        await openSpaceSettings(
          tester,
          permissions: const [AccordPermission.moderateMembers],
        );

        expect(find.text('Reports'), findsOneWidget);
        expect(find.text('Banned members'), findsNothing);
      },
    );
  });

  group('Member popout moderation guards (#428, #429)', () {
    Future<(ProviderContainer, List<http.Request>)> openPopout(
      WidgetTester tester, {
      required AccordSpace space,
      required Map<String, AccordMember> members,
      required String targetUserId,
      AccordUser? cachedTargetUser,
      String currentUserId = 'actor',
      bool currentUserIsAdmin = false,
      Future<http.Response> Function(http.Request)? onRequest,
    }) async {
      resetMemberPopoutAnchor();
      final requests = <http.Request>[];
      final server = AccordServer.fromBaseUrl('https://accord.example.test');
      final session = AccordSession(
        server: server,
        token: 't',
        userId: currentUserId,
        username: 'actor',
        isAdmin: currentUserIsAdmin,
      );
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((req) async {
          requests.add(req);
          if (onRequest != null) return onRequest(req);
          return _json({'data': {}});
        }),
      );
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWithValue(
            AccordAuthLoggedIn(client: client, session: session),
          ),
          blockedUsersControllerProvider(
            session.key,
          ).overrideWith(_FakeBlockedUsers.new),
          settingsControllerProvider.overrideWith(_FakeSettings.new),
          accordMembersControllerProvider(
            session.key,
            space.id,
          ).overrideWith(() => _FakeMembers(members)),
        ],
      );
      final connections = container.read(
        connectionsControllerProvider.notifier,
      );
      connections.register(session);
      connections.setActive(session.key);
      container.read(spacesControllerProvider.notifier).setSpaces([space]);
      if (cachedTargetUser != null) {
        container
            .read(accordUsersControllerProvider(session.key).notifier)
            .upsert(cachedTargetUser);
      }
      addTearDown(() async {
        resetMemberPopoutAnchor();
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await client.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAccordMemberPopout(
                    context,
                    spaceId: space.id,
                    userId: targetUserId,
                  ),
                  child: const Text('Open popout'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open popout'));
      await tester.pumpAndSettle();
      return (container, requests);
    }

    testWidgets('Kick requires confirmation before calling API', (
      tester,
    ) async {
      final roles = [
        AccordRole(
          id: 'mod',
          position: 5,
          permissions: const [AccordPermission.kickMembers],
        ),
        AccordRole(id: 'member', position: 1),
      ];
      final space = AccordSpace(id: 's1', ownerId: 'owner', roles: roles);
      final bob = AccordUser(id: 'bob', username: 'bob', displayName: 'Bob');
      final (_, requests) = await openPopout(
        tester,
        space: space,
        targetUserId: 'bob',
        members: {
          'actor': AccordMember(userId: 'actor', spaceId: 's1', roles: ['mod']),
          'bob': AccordMember(
            userId: 'bob',
            spaceId: 's1',
            roles: ['member'],
            user: bob,
          ),
        },
      );

      // Tap Kick member -> confirmation dialog appears; nothing sent yet.
      await tester.tap(find.text('Kick member'));
      await tester.pumpAndSettle();
      expect(find.text('Kick Bob from the space?'), findsOneWidget);
      expect(requests.where((r) => r.method == 'DELETE'), isEmpty);

      // Cancel -> still nothing sent.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(requests.where((r) => r.method == 'DELETE'), isEmpty);

      // Confirm -> DELETE kick is sent.
      await tester.tap(find.text('Kick member'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Kick'));
      await tester.pumpAndSettle();
      expect(
        requests.any(
          (r) => r.method == 'DELETE' && r.url.path.endsWith('/members/bob'),
        ),
        isTrue,
      );
    });

    testWidgets('hides Kick/Ban/Timeout for the space owner', (tester) async {
      final roles = [
        AccordRole(
          id: 'low-admin',
          position: 5,
          permissions: const [
            AccordPermission.administrator,
            AccordPermission.kickMembers,
            AccordPermission.banMembers,
            AccordPermission.moderateMembers,
          ],
        ),
      ];
      final space = AccordSpace(id: 's1', ownerId: 'owner', roles: roles);
      final ownerUser = AccordUser(id: 'owner', username: 'owner');

      await openPopout(
        tester,
        space: space,
        targetUserId: 'owner',
        members: {
          'actor': AccordMember(
            userId: 'actor',
            spaceId: 's1',
            roles: ['low-admin'],
          ),
          'owner': AccordMember(
            userId: 'owner',
            spaceId: 's1',
            user: ownerUser,
          ),
        },
      );
      expect(find.text('Kick member'), findsNothing);
      expect(find.text('Ban member'), findsNothing);
      expect(find.text('Time out…'), findsNothing);
    });

    testWidgets(
      'hides Kick/Ban/Timeout for higher roles even when actor holds administrator on a lower role',
      (tester) async {
        final roles = [
          AccordRole(
            id: 'low-admin',
            position: 5,
            permissions: const [
              AccordPermission.administrator,
              AccordPermission.kickMembers,
              AccordPermission.banMembers,
              AccordPermission.moderateMembers,
            ],
          ),
          AccordRole(id: 'high-role', position: 10),
        ];
        final space = AccordSpace(id: 's1', ownerId: 'owner', roles: roles);
        final higherUser = AccordUser(id: 'higher', username: 'higher');

        await openPopout(
          tester,
          space: space,
          targetUserId: 'higher',
          members: {
            'actor': AccordMember(
              userId: 'actor',
              spaceId: 's1',
              roles: ['low-admin'],
            ),
            'higher': AccordMember(
              userId: 'higher',
              spaceId: 's1',
              roles: ['high-role'],
              user: higherUser,
            ),
          },
        );
        expect(find.text('Kick member'), findsNothing);
        expect(find.text('Ban member'), findsNothing);
        expect(find.text('Time out…'), findsNothing);
      },
    );

    testWidgets('hides Kick and Timeout for non-members while keeping Ban', (
      tester,
    ) async {
      final roles = [
        AccordRole(
          id: 'mod',
          position: 5,
          permissions: const [
            AccordPermission.kickMembers,
            AccordPermission.banMembers,
            AccordPermission.moderateMembers,
          ],
        ),
      ];
      final space = AccordSpace(id: 's1', ownerId: 'owner', roles: roles);
      final departed = AccordUser(id: 'past', username: 'past');

      await openPopout(
        tester,
        space: space,
        targetUserId: 'past',
        cachedTargetUser: departed,
        members: {
          'actor': AccordMember(userId: 'actor', spaceId: 's1', roles: ['mod']),
        },
      );

      expect(find.text('Kick member'), findsNothing);
      expect(find.text('Time out…'), findsNothing);
      expect(find.text('Ban member'), findsOneWidget);
    });

    testWidgets(
      'failed ban with "does not exist" reports error instead of succeeding (#429)',
      (tester) async {
        final roles = [
          AccordRole(
            id: 'mod',
            position: 5,
            permissions: const [AccordPermission.banMembers],
          ),
        ];
        final space = AccordSpace(id: 's1', ownerId: 'owner', roles: roles);
        final ghost = AccordUser(id: 'ghost', username: 'ghost');
        final (container, _) = await openPopout(
          tester,
          space: space,
          targetUserId: 'ghost',
          members: {
            'actor': AccordMember(
              userId: 'actor',
              spaceId: 's1',
              roles: ['mod'],
            ),
            'ghost': AccordMember(userId: 'ghost', spaceId: 's1', user: ghost),
          },
          onRequest: (req) async {
            if (req.method == 'PUT' && req.url.path.contains('/bans/ghost')) {
              return _json({
                'error': {
                  'code': 'bad_request',
                  'message': 'referenced resource does not exist',
                },
              }, status: 400);
            }
            return _json({'data': {}});
          },
        );

        await tester.tap(find.text('Ban member'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Ban'));
        await tester.pumpAndSettle();

        // Popout stays open with the error, and roster entry is not removed.
        expect(
          find.textContaining('referenced resource does not exist'),
          findsOneWidget,
        );
        final serverKey = container
            .read(connectionsControllerProvider)
            .activeKey!;
        expect(
          container
              .read(accordMembersControllerProvider(serverKey, 's1'))
              ?.containsKey('ghost'),
          isTrue,
        );
      },
    );
  });

  group('Ban list UI fixes (#433)', () {
    Future<(ProviderContainer, List<String>)> openBanList(
      WidgetTester tester, {
      required Future<http.Response> Function(http.Request) responder,
    }) async {
      final calls = <String>[];
      final server = AccordServer.fromBaseUrl('https://accord.example.test');
      final session = AccordSession(
        server: server,
        token: 't',
        userId: 'mod',
        username: 'mod',
      );
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((req) async {
          calls.add('${req.method} ${req.url.path}');
          return responder(req);
        }),
      );
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWithValue(
            AccordAuthLoggedIn(client: client, session: session),
          ),
          accordMembersControllerProvider(session.key, 's1').overrideWith(
            () => _FakeMembers({
              'owner': AccordMember(userId: 'owner', spaceId: 's1'),
            }),
          ),
        ],
      );
      final connections = container.read(
        connectionsControllerProvider.notifier,
      );
      connections.register(session);
      connections.setActive(session.key);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await client.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAccordBanList(context, spaceId: 's1'),
                  child: const Text('Open bans'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open bans'));
      await tester.pumpAndSettle();
      return (container, calls);
    }

    testWidgets('shows error/Retry state instead of Loading… on failed load', (
      tester,
    ) async {
      await openBanList(
        tester,
        responder: (_) async => _json({
          'error': {'code': 'internal', 'message': 'server error'},
        }, status: 500),
      );

      expect(find.text('Loading…'), findsNothing);
      expect(find.text('Could not load bans.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('successful unban clears stale error', (tester) async {
      var unbanAttempts = 0;
      await openBanList(
        tester,
        responder: (req) async {
          if (req.method == 'GET') {
            return _json({
              'data': [
                {
                  'user_id': 'u1',
                  'reason': 'spam',
                  'user': {'id': 'u1', 'username': 'alice'},
                },
              ],
            });
          }
          unbanAttempts++;
          if (unbanAttempts == 1) {
            return _json({
              'error': {'code': 'err', 'message': 'temporary failure'},
            }, status: 500);
          }
          return _json({'data': {}});
        },
      );

      // First unban fails -> error shown.
      await tester.tap(find.text('Unban'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Unban'));
      await tester.pumpAndSettle();
      expect(find.textContaining('temporary failure'), findsOneWidget);

      // Second unban succeeds -> stale error cleared.
      await tester.tap(find.text('Unban'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Unban'));
      await tester.pumpAndSettle();
      expect(find.textContaining('temporary failure'), findsNothing);
      expect(find.text('No bans in this space.'), findsOneWidget);
    });

    testWidgets('bulk unban only unbans rows visible under the search filter', (
      tester,
    ) async {
      final (_, calls) = await openBanList(
        tester,
        responder: (req) async {
          if (req.method == 'GET') {
            return _json({
              'data': [
                {
                  'user_id': 'u1',
                  'reason': 'spam',
                  'user': {'id': 'u1', 'username': 'alice'},
                },
                {
                  'user_id': 'u2',
                  'reason': 'trolling',
                  'user': {'id': 'u2', 'username': 'bob'},
                },
              ],
            });
          }
          return _json({'data': {}});
        },
      );

      // Select both Alice and Bob.
      final checkboxes = find.byType(Checkbox);
      await tester.tap(checkboxes.at(0));
      await tester.pump();
      await tester.tap(checkboxes.at(1));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      // Filter down to Alice only.
      await tester.enterText(find.byType(TextField), 'alice');
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);

      // Bulk unban should only unban Alice (u1), not Bob (u2).
      await tester.tap(find.text('Unban selected'));
      await tester.pumpAndSettle();
      expect(
        find.text('Allow 1 member(s) back into the space?'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Unban'));
      await tester.pumpAndSettle();

      expect(calls, contains('DELETE /api/v1/spaces/s1/bans/u1'));
      expect(calls, isNot(contains('DELETE /api/v1/spaces/s1/bans/u2')));
    });
  });

  group('Per-space Reports panel pagination & filter updates (#434)', () {
    Future<List<String>> openReportsPanel(
      WidgetTester tester, {
      required Future<http.Response> Function(http.Request) responder,
    }) async {
      final calls = <String>[];
      final server = AccordServer.fromBaseUrl('https://accord.example.test');
      final session = AccordSession(
        server: server,
        token: 't',
        userId: 'owner',
        username: 'owner',
      );
      final client = AccordClient(
        token: 't',
        baseUrl: server.baseUrl,
        httpClient: MockClient((req) async {
          calls.add('${req.method} ${req.url.path}?${req.url.query}');
          return responder(req);
        }),
      );
      final container = ProviderContainer(
        overrides: [
          accordAuthProvider.overrideWithValue(
            AccordAuthLoggedIn(client: client, session: session),
          ),
          accordMembersControllerProvider(session.key, 's1').overrideWith(
            () => _FakeMembers({
              'owner': AccordMember(userId: 'owner', spaceId: 's1'),
            }),
          ),
        ],
      );
      final connections = container.read(
        connectionsControllerProvider.notifier,
      );
      connections.register(session);
      connections.setActive(session.key);
      container.read(spacesControllerProvider.notifier).setSpaces([
        AccordSpace(id: 's1', name: 'Space', ownerId: 'owner'),
      ]);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await client.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showReportsPanel(context, spaceId: 's1'),
                  child: const Text('Open reports'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open reports'));
      await tester.pumpAndSettle();
      return calls;
    }

    testWidgets(
      'reloads next page instead of showing "No reports" when resolving empties a full page',
      (tester) async {
        var pageLoads = 0;
        await openReportsPanel(
          tester,
          responder: (req) async {
            if (req.method == 'GET' && req.url.path.endsWith('/reports')) {
              pageLoads++;
              if (pageLoads == 1) {
                // Full page of 25 pending reports -> hasMore becomes true.
                return _json({
                  'data': [
                    for (var i = 1; i <= 25; i++)
                      {
                        'id': 'r$i',
                        'space_id': 's1',
                        'target_type': 'user',
                        'target_id': 'u$i',
                        'category': 'spam',
                        'description': 'Report $i',
                        'status': 'pending',
                      },
                  ],
                });
              }
              return _json({
                'data': [
                  {
                    'id': 'r26',
                    'space_id': 's1',
                    'target_type': 'user',
                    'target_id': 'u26',
                    'category': 'spam',
                    'description': 'Second page report',
                    'status': 'pending',
                  },
                ],
              });
            }
            if (req.method == 'GET' && req.url.path.contains('/users/')) {
              return _json({'data': null}, status: 404);
            }
            return _json({
              'data': {'id': 'ok', 'status': 'actioned'},
            });
          },
        );

        expect(pageLoads, 1);
        for (var i = 0; i < 25; i++) {
          await tester.tap(find.widgetWithText(FilledButton, 'Resolve').first);
          await tester.pumpAndSettle();
        }

        // Clearing the 25th item with hasMore=true reloaded the next page!
        expect(pageLoads, 2);
        expect(find.text('Second page report'), findsOneWidget);
        expect(find.text('No reports'), findsNothing);
      },
    );

    testWidgets(
      'under All filter, resolving updates row status in place instead of removing it',
      (tester) async {
        await openReportsPanel(
          tester,
          responder: (req) async {
            if (req.method == 'GET' && req.url.path.endsWith('/reports')) {
              return _json({
                'data': [
                  {
                    'id': 'r1',
                    'space_id': 's1',
                    'target_type': 'user',
                    'target_id': 'u1',
                    'category': 'spam',
                    'description': 'Keep me visible',
                    'status': 'pending',
                  },
                ],
              });
            }
            if (req.method == 'GET' && req.url.path.contains('/users/')) {
              return _json({'data': null}, status: 404);
            }
            return _json({
              'data': {'id': 'r1', 'status': 'actioned'},
            });
          },
        );

        // Switch to All filter.
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        expect(find.text('Keep me visible'), findsOneWidget);

        // Resolve the report -> stays in list with updated status.
        await tester.tap(find.widgetWithText(FilledButton, 'Resolve'));
        await tester.pumpAndSettle();
        expect(find.text('Keep me visible'), findsOneWidget);
        expect(find.text('· Actioned'), findsOneWidget);
      },
    );
  });
}
