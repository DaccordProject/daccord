import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/views/accord_member_popout.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/user/views/friend_action_button.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeMembers extends AccordMembersController {
  _FakeMembers(this._members);

  final Map<String, AccordMember> _members;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      _members;
}

class _FakeSpaces extends SpacesController {
  _FakeSpaces(this._spaces);

  final List<AccordSpace> _spaces;

  @override
  List<AccordSpace>? build() => _spaces;
}

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  /// Mutable fake relationship state keyed by user id, plus recorded requests.
  ({
    ProviderContainer container,
    List<http.Request> requests,
    Map<String, int> types,
  })
  makeHarness({
    Map<String, int> initialTypes = const {},
    Map<String, AccordMember> members = const {},
    int? mutationErrorStatus,
    String? mutationErrorMessage,
  }) {
    final requests = <http.Request>[];
    final types = Map<String, int>.of(initialTypes);
    final server = AccordServer.fromBaseUrl('https://accord.example.test');
    final client = AccordClient(
      token: 'test-token',
      tokenType: 'Bearer',
      baseUrl: server.baseUrl,
      gatewayUrl: server.gatewayUrl,
      cdnUrl: server.cdnUrl,
      httpClient: MockClient((request) async {
        requests.add(request);
        final path = request.url.path;
        if (request.method == 'GET' && path.endsWith('/users/@me/relationships')) {
          return _json({
            'data': [
              for (final entry in types.entries)
                {
                  'id': 'rel-${entry.key}',
                  'type': entry.value,
                  'user': {'id': entry.key, 'username': entry.key},
                },
            ],
          });
        }
        if (path.contains('/users/@me/relationships/')) {
          final targetId = path.split('/').last;
          if (mutationErrorStatus != null) {
            return _json({
              if (mutationErrorMessage != null) 'message': mutationErrorMessage,
            }, mutationErrorStatus);
          }
          if (request.method == 'PUT') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final requestedType = body['type'] as int;
            // Mirror server behaviour: sending type 1 while no relationship
            // exists creates an outgoing request (4); accepting an incoming
            // request (3) promotes it to friend (1).
            if (requestedType == 1) {
              types[targetId] = types[targetId] == 3 ? 1 : 4;
            } else {
              types[targetId] = requestedType;
            }
            return _json({'data': null});
          }
          if (request.method == 'DELETE') {
            types.remove(targetId);
            return _json({'data': null});
          }
        }
        if (request.method == 'GET' && path.contains('/users/')) {
          return _json({'message': 'Unknown user'}, 404);
        }
        return _json({'data': null});
      }),
    );
    final container = ProviderContainer(
      overrides: [
        accordAuthProvider.overrideWithValue(
          AccordAuthLoggedIn(
            client: client,
            session: AccordSession(
              server: server,
              token: 'test-token',
              userId: 'me',
              username: 'me',
            ),
          ),
        ),
        accordMembersControllerProvider('', 'space1').overrideWith(
          () => _FakeMembers(members),
        ),
        spacesControllerProvider.overrideWith(
          () => _FakeSpaces([AccordSpace(id: 'space1', name: 'General')]),
        ),
        settingsControllerProvider.overrideWith(_FakeSettings.new),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(client.dispose);
    return (container: container, requests: requests, types: types);
  }

  Widget wrap(ProviderContainer container, Widget child) =>
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          key: ValueKey(container),
          theme: buildAppTheme(AppThemePreset.dark),
          home: Scaffold(body: child),
        ),
      );

  testWidgets('none state shows Add friend and sends friend request', (
    tester,
  ) async {
    final harness = makeHarness();
    await tester.pumpWidget(
      wrap(
        harness.container,
        FriendActionButton(user: AccordUser(id: 'u2', username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add friend'), findsOneWidget);
    await tester.tap(find.text('Add friend'));
    await tester.pumpAndSettle();

    final put = harness.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.url.path, endsWith('/users/@me/relationships/u2'));
    expect(jsonDecode(put.body), {'type': 1});
    expect(find.text('Cancel request'), findsOneWidget);
  });

  testWidgets('pending outgoing state shows Cancel request and cancels', (
    tester,
  ) async {
    final harness = makeHarness(initialTypes: {'u2': 4});
    await tester.pumpWidget(
      wrap(
        harness.container,
        FriendActionButton(user: AccordUser(id: 'u2', username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cancel request'), findsOneWidget);
    await tester.tap(find.text('Cancel request'));
    await tester.pumpAndSettle();

    final del = harness.requests.singleWhere((r) => r.method == 'DELETE');
    expect(del.url.path, endsWith('/users/@me/relationships/u2'));
    expect(find.text('Add friend'), findsOneWidget);
  });

  testWidgets('pending incoming state shows Accept and Decline', (
    tester,
  ) async {
    final harness = makeHarness(initialTypes: {'u2': 3});
    await tester.pumpWidget(
      wrap(
        harness.container,
        FriendActionButton(user: AccordUser(id: 'u2', username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();

    final put = harness.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.url.path, endsWith('/users/@me/relationships/u2'));
    expect(jsonDecode(put.body), {'type': 1});
    expect(find.text('Remove friend'), findsOneWidget);
  });

  testWidgets('pending incoming Decline deletes the request', (tester) async {
    final harness = makeHarness(initialTypes: {'u2': 3});
    await tester.pumpWidget(
      wrap(
        harness.container,
        FriendActionButton(user: AccordUser(id: 'u2', username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();

    final del = harness.requests.singleWhere((r) => r.method == 'DELETE');
    expect(del.url.path, endsWith('/users/@me/relationships/u2'));
    expect(find.text('Add friend'), findsOneWidget);
  });

  testWidgets('friend state confirms before removing friend', (tester) async {
    final harness = makeHarness(initialTypes: {'u2': 1});
    await tester.pumpWidget(
      wrap(
        harness.container,
        FriendActionButton(user: AccordUser(id: 'u2', username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Remove friend'), findsOneWidget);
    await tester.tap(find.text('Remove friend'));
    await tester.pumpAndSettle();

    // Confirmation dialog appears; cancelling leaves friendship intact.
    expect(find.text('Remove bob from your friends?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(harness.requests.where((r) => r.method == 'DELETE'), isEmpty);
    expect(find.text('Remove friend'), findsOneWidget);

    // Confirming deletes the relationship and transitions back to Add friend.
    await tester.tap(find.text('Remove friend'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    final del = harness.requests.singleWhere((r) => r.method == 'DELETE');
    expect(del.url.path, endsWith('/users/@me/relationships/u2'));
    expect(find.text('Add friend'), findsOneWidget);
  });

  testWidgets('hides on blocked user, self, bot, and system accounts', (
    tester,
  ) async {
    final blockedHarness = makeHarness(initialTypes: {'u2': 2});
    await tester.pumpWidget(
      wrap(
        blockedHarness.container,
        FriendActionButton(user: AccordUser(id: 'u2', username: 'bob')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-friend-action')), findsNothing);

    for (final user in [
      AccordUser(id: 'me', username: 'me'),
      AccordUser(id: 'me@accord.example.test', username: 'me'),
      AccordUser(id: 'bot1', username: 'helper-bot', bot: true),
      AccordUser(id: 'sys1', username: 'system', system: true),
    ]) {
      final harness = makeHarness();
      await tester.pumpWidget(
        wrap(harness.container, FriendActionButton(user: user)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-friend-action')), findsNothing);
      expect(harness.requests, isEmpty);
    }
  });

  testWidgets('member popout integrates friend actions and hides on self/bot/webhook', (
    tester,
  ) async {
    Future<void> closePopout() async {
      final dialog = find.byType(Dialog);
      if (dialog.evaluate().isNotEmpty) {
        Navigator.of(tester.element(dialog)).pop();
        await tester.pumpAndSettle();
      }
    }

    Future<void> openPopout(
      ProviderContainer container,
      String targetUserId,
    ) async {
      await closePopout();
      await tester.pumpWidget(
        wrap(
          container,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showAccordMemberPopout(
                context,
                spaceId: 'space1',
                userId: targetUserId,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    final regularUser = AccordUser(id: 'u2', username: 'bob');
    final selfUser = AccordUser(id: 'me', username: 'me');
    final botUser = AccordUser(id: 'bot1', username: 'helper', bot: true);
    final members = <String, AccordMember>{
      'u2': AccordMember(userId: 'u2', spaceId: 'space1', user: regularUser),
      'me': AccordMember(userId: 'me', spaceId: 'space1', user: selfUser),
      'bot1': AccordMember(userId: 'bot1', spaceId: 'space1', user: botUser),
    };

    // Regular member shows Add friend and surfaces errors inline.
    final errorHarness = makeHarness(
      members: members,
      mutationErrorStatus: 403,
      mutationErrorMessage: 'Not accepting friend requests',
    );
    await openPopout(errorHarness.container, 'u2');
    expect(find.text('Add friend'), findsOneWidget);
    await tester.tap(find.text('Add friend'));
    await tester.pumpAndSettle();
    expect(find.text('Not accepting friend requests'), findsOneWidget);

    // Self member hides friend button.
    final selfHarness = makeHarness(members: members);
    await openPopout(selfHarness.container, 'me');
    expect(find.byKey(const Key('profile-friend-action')), findsNothing);
    expect(
      selfHarness.requests.where((r) => r.url.path.contains('/relationships')),
      isEmpty,
    );

    // Bot member hides friend button.
    final botHarness = makeHarness(members: members);
    await openPopout(botHarness.container, 'bot1');
    expect(find.byKey(const Key('profile-friend-action')), findsNothing);
    expect(
      botHarness.requests.where((r) => r.url.path.contains('/relationships')),
      isEmpty,
    );

    // Webhook / unresolved author (not a member, /users/<id> 404) hides friend button.
    final webhookHarness = makeHarness(members: members);
    await openPopout(webhookHarness.container, 'wh-1');
    expect(find.byKey(const Key('profile-friend-action')), findsNothing);

    await closePopout();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('incoming Accept and Decline fit without overflow on mobile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final regularUser = AccordUser(id: 'u2', username: 'bob');
    final harness = makeHarness(
      initialTypes: {'u2': 3},
      members: {
        'u2': AccordMember(userId: 'u2', spaceId: 'space1', user: regularUser),
      },
    );
    await tester.pumpWidget(
      wrap(
        harness.container,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAccordMemberPopout(
              context,
              spaceId: 'space1',
              userId: 'u2',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
  });
}
