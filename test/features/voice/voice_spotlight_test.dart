import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _selfId = 'u1';
final _server = AccordServer.fromBaseUrl('https://accord.example.test');
final _session = AccordSession(
  server: _server,
  token: 'test-token',
  userId: _selfId,
  username: 'me',
);
final _serverKey = _session.key;

class _FakeAuth extends AccordAuth {
  _FakeAuth(this._client);
  final AccordClient _client;

  @override
  AccordAuthState build() =>
      AccordAuthLoggedIn(client: _client, session: _session);

  @override
  AccordClient? clientForKey(String key) => key == _serverKey ? _client : null;
}

class _ActiveConnections extends ConnectionsController {
  @override
  ConnectionsState build() => ConnectionsState(activeKey: _serverKey);
}

class _ConnectedVoice extends VoiceController {
  _ConnectedVoice({this.watched = const {}});

  final Set<String> watched;

  @override
  VoiceConnection build() {
    final session = VoiceSession();
    for (final userId in watched) {
      session.setWatchingStream(userId, true);
    }
    debugSession = session;
    return VoiceConnection(
      channelId: 'c1',
      spaceId: 's1',
      serverKey: _serverKey,
    );
  }
}

class _FakeVoiceStates extends VoiceStatesController {
  _FakeVoiceStates(this._states);
  final Map<String, AccordVoiceState> _states;

  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => {
    'c1': _states,
  };
}

class _FakeUsers extends AccordUsersController {
  _FakeUsers(this._users);
  final Map<String, AccordUser> _users;

  @override
  Map<String, AccordUser> build(String serverKey) => _users;

  @override
  void ensure(String userId) {}
}

class _FakeMembers extends AccordMembersController {
  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      const {};
}

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

Future<void> _pumpVoiceView(
  WidgetTester tester, {
  required Map<String, AccordVoiceState> states,
  Set<String> watched = const {},
}) async {
  tester.view.physicalSize = const Size(1000, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final client = AccordClient(
    token: 'test-token',
    tokenType: 'Bearer',
    baseUrl: _server.baseUrl,
    gatewayUrl: _server.gatewayUrl,
    cdnUrl: _server.cdnUrl,
    httpClient: MockClient((_) async => http.Response('{}', 200)),
  );
  addTearDown(client.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accordAuthProvider.overrideWith(() => _FakeAuth(client)),
        connectionsControllerProvider.overrideWith(_ActiveConnections.new),
        settingsControllerProvider.overrideWith(_FakeSettings.new),
        voiceControllerProvider.overrideWith(
          () => _ConnectedVoice(watched: watched),
        ),
        voiceStatesControllerProvider(
          _serverKey,
        ).overrideWith(() => _FakeVoiceStates(states)),
        accordUsersControllerProvider(_serverKey).overrideWith(
          () => _FakeUsers({
            'u1': AccordUser(id: 'u1', username: 'me', displayName: 'Me'),
            'u2': AccordUser(id: 'u2', username: 'alice', displayName: 'Alice'),
            'u3': AccordUser(id: 'u3', username: 'bob', displayName: 'Bob'),
          }),
        ),
        accordMembersControllerProvider(
          _serverKey,
          's1',
        ).overrideWith(_FakeMembers.new),
      ],
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: const Scaffold(
          body: VoiceChannelView(
            channelId: 'c1',
            spaceId: 's1',
            channelName: 'general-voice',
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _doubleTap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Asserts that [spotlightKey] is in the main spotlight area (not inside the
/// horizontal thumbnail [ListView] strip) and [stripKeys] are in the strip.
void _expectSpotlighted(
  WidgetTester tester,
  Key spotlightKey,
  List<Key> stripKeys,
) {
  final listView = find.byType(ListView);
  expect(listView, findsOneWidget);
  expect(find.byKey(spotlightKey), findsOneWidget);
  expect(
    find.descendant(of: listView, matching: find.byKey(spotlightKey)),
    findsNothing,
  );
  for (final key in stripKeys) {
    expect(
      find.descendant(of: listView, matching: find.byKey(key)),
      findsOneWidget,
    );
  }
  expect(
    tester.getSize(find.byKey(spotlightKey)).height,
    greaterThan(tester.getSize(find.byKey(stripKeys.first)).height),
  );
}

void main() {
  testWidgets(
    'default spotlight prioritizes a remote screen share over our own',
    (tester) async {
      await _pumpVoiceView(
        tester,
        states: {
          // Local user appears first in the state map and is also sharing.
          'u1': AccordVoiceState(userId: 'u1', channelId: 'c1', selfStream: true),
          'u2': AccordVoiceState(userId: 'u2', channelId: 'c1', selfStream: true),
        },
        watched: const {'u2'},
      );

      _expectSpotlighted(
        tester,
        const ValueKey('u2:true'),
        const [
          ValueKey('u1:false'),
          ValueKey('u1:true'),
          ValueKey('u2:false'),
        ],
      );
    },
  );

  testWidgets(
    'double-tapping a peer screen share spotlights the screen, not their avatar',
    (tester) async {
      await _pumpVoiceView(
        tester,
        states: {
          'u1': AccordVoiceState(userId: 'u1', channelId: 'c1'),
          'u2': AccordVoiceState(userId: 'u2', channelId: 'c1', selfStream: true),
          'u3': AccordVoiceState(userId: 'u3', channelId: 'c1', selfStream: true),
        },
        watched: const {'u2', 'u3'},
      );

      // u2's screen share is spotlighted initially; double-tap u3's screen share.
      await _doubleTap(tester, find.byKey(const ValueKey('u3:true')));

      _expectSpotlighted(
        tester,
        const ValueKey('u3:true'),
        const [
          ValueKey('u1:false'),
          ValueKey('u2:false'),
          ValueKey('u2:true'),
          ValueKey('u3:false'),
        ],
      );

      // Double-tapping u3's avatar tile switches the spotlight to their avatar.
      await _doubleTap(tester, find.byKey(const ValueKey('u3:false')));

      _expectSpotlighted(
        tester,
        const ValueKey('u3:false'),
        const [
          ValueKey('u1:false'),
          ValueKey('u2:false'),
          ValueKey('u2:true'),
          ValueKey('u3:true'),
        ],
      );

      // Double-tapping the spotlighted tile again clears the manual pin back to
      // the default screen share.
      await _doubleTap(tester, find.byKey(const ValueKey('u3:false')));

      _expectSpotlighted(
        tester,
        const ValueKey('u2:true'),
        const [
          ValueKey('u1:false'),
          ValueKey('u2:false'),
          ValueKey('u3:false'),
          ValueKey('u3:true'),
        ],
      );
    },
  );
}
