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
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show debugScreenShareCapturesApp;
import 'package:bonfire/features/voice/views/voice_pip_overlay.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

const _selfId = 'u1';
const _peerId = 'u2';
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

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _FakeMembers extends AccordMembersController {
  @override
  Map<String, AccordMember> build(String serverKey, String spaceId) => const {};
}

class _FakeUsers extends AccordUsersController {
  @override
  Map<String, AccordUser> build(String serverKey) => {
    _selfId: AccordUser(id: _selfId, username: 'me', displayName: 'Me'),
    _peerId: AccordUser(id: _peerId, username: 'alice', displayName: 'Alice'),
  };

  @override
  void ensure(String userId) {}
}

class _SeededVoiceStates extends VoiceStatesController {
  _SeededVoiceStates(this._states);
  final Map<String, AccordVoiceState> _states;

  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => {
    'c1': _states,
  };
}

class _ConnectedVoice extends VoiceController {
  _ConnectedVoice({this.selfStream = true});
  final bool selfStream;

  @override
  VoiceConnection build() => VoiceConnection(
    channelId: 'c1',
    spaceId: 's1',
    serverKey: _serverKey,
    selfStream: selfStream,
  );
}

AccordClient _dummyClient() => AccordClient(
  token: 'test-token',
  tokenType: 'Bearer',
  baseUrl: 'https://accord.example.test',
  gatewayUrl: 'wss://accord.example.test/ws',
  httpClient: MockClient((_) async => http.Response('[]', 200)),
);

Widget _voiceViewHost({
  required AccordClient client,
  required Map<String, AccordVoiceState> states,
  bool selfStream = true,
}) {
  final voice = _ConnectedVoice(selfStream: selfStream)
    ..debugSession = VoiceSession();
  return ProviderScope(
    overrides: [
      accordAuthProvider.overrideWith(() => _FakeAuth(client)),
      connectionsControllerProvider.overrideWith(_ActiveConnections.new),
      settingsControllerProvider.overrideWith(_FakeSettings.new),
      accordMembersControllerProvider(
        _serverKey,
        's1',
      ).overrideWith(_FakeMembers.new),
      accordUsersControllerProvider(_serverKey).overrideWith(_FakeUsers.new),
      voiceStatesControllerProvider(
        _serverKey,
      ).overrideWith(() => _SeededVoiceStates(states)),
      voiceControllerProvider.overrideWith(() => voice),
    ],
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: const Scaffold(
        body: VoiceChannelView(
          channelId: 'c1',
          spaceId: 's1',
          channelName: 'Lounge',
        ),
      ),
    ),
  );
}

void main() {
  tearDown(() => debugScreenShareCapturesApp = null);

  testWidgets(
    'mobile own screen share renders "You\'re sharing your screen" card with no VideoTrackRenderer',
    (tester) async {
      debugScreenShareCapturesApp = true;
      final client = _dummyClient();
      addTearDown(client.dispose);

      await tester.pumpWidget(
        _voiceViewHost(
          client: client,
          states: {
            _selfId: AccordVoiceState(
              userId: _selfId,
              channelId: 'c1',
              selfStream: true,
            ),
            _peerId: AccordVoiceState(userId: _peerId, channelId: 'c1'),
          },
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('own-share-card')), findsOneWidget);
      expect(find.text("You're sharing your screen"), findsOneWidget);
      expect(find.byType(lk.VideoTrackRenderer), findsNothing);
    },
  );

  testWidgets(
    'mobile remote participant screen share does not render the own-share card',
    (tester) async {
      debugScreenShareCapturesApp = true;
      final client = _dummyClient();
      addTearDown(client.dispose);

      await tester.pumpWidget(
        _voiceViewHost(
          client: client,
          selfStream: false,
          states: {
            _selfId: AccordVoiceState(userId: _selfId, channelId: 'c1'),
            _peerId: AccordVoiceState(
              userId: _peerId,
              channelId: 'c1',
              selfStream: true,
            ),
          },
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('own-share-card')), findsNothing);
    },
  );

  testWidgets(
    'desktop own screen share does not replace preview with the mobile card',
    (tester) async {
      debugScreenShareCapturesApp = false;
      final client = _dummyClient();
      addTearDown(client.dispose);

      await tester.pumpWidget(
        _voiceViewHost(
          client: client,
          states: {
            _selfId: AccordVoiceState(
              userId: _selfId,
              channelId: 'c1',
              selfStream: true,
            ),
          },
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('own-share-card')), findsNothing);
    },
  );

  testWidgets(
    'VoicePipOverlay does not float a mirror-loop PiP for own mobile screen share',
    (tester) async {
      debugScreenShareCapturesApp = true;
      final client = _dummyClient();
      addTearDown(client.dispose);
      final voice = _ConnectedVoice(selfStream: true)
        ..debugSession = VoiceSession();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWith(() => _FakeAuth(client)),
            connectionsControllerProvider.overrideWith(_ActiveConnections.new),
            settingsControllerProvider.overrideWith(_FakeSettings.new),
            voiceStatesControllerProvider(_serverKey).overrideWith(
              () => _SeededVoiceStates({
                _selfId: AccordVoiceState(
                  userId: _selfId,
                  channelId: 'c1',
                  selfStream: true,
                ),
              }),
            ),
            voiceControllerProvider.overrideWith(() => voice),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Stack(
                children: [
                  const SizedBox.expand(),
                  VoicePipOverlay(
                    shownChannelId: 'other-channel',
                    onOpen: (_, _) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.open_in_full), findsNothing);
      expect(find.byType(lk.VideoTrackRenderer), findsNothing);
    },
  );
}
