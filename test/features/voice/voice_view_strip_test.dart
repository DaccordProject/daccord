import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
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

const _channelId = 'vc1';
const _spaceId = 's1';

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _WatchingVoiceSession extends VoiceSession {
  @override
  bool isWatchingStream(String userId) => userId == 'u2';
}

class _ConnectedVoiceController extends VoiceController {
  @override
  VoiceConnection build() {
    debugSession = _WatchingVoiceSession();
    return const VoiceConnection(
      channelId: _channelId,
      spaceId: _spaceId,
      sessionState: VoiceSessionState.connected,
    );
  }
}

class _FakeVoiceStates extends VoiceStatesController {
  _FakeVoiceStates(this._states);
  final Map<String, Map<String, AccordVoiceState>> _states;

  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => _states;
}

class _FakeMembers extends AccordMembersController {
  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      const {};
}

class _FakeUsers extends AccordUsersController {
  _FakeUsers(this._users);
  final Map<String, AccordUser> _users;

  @override
  Map<String, AccordUser> build(String serverKey) => _users;

  @override
  void ensure(String userId) {}
}

({Widget app, AccordClient client}) _host({required bool fullScreen}) {
  final server = AccordServer.fromBaseUrl('https://accord.example.test');
  final client = AccordClient(
    token: 'test-token',
    tokenType: 'Bearer',
    baseUrl: server.baseUrl,
    gatewayUrl: server.gatewayUrl,
    cdnUrl: server.cdnUrl,
    httpClient: MockClient(
      (_) async =>
          http.Response('[]', 200, headers: {'content-type': 'application/json'}),
    ),
  );
  final app = ProviderScope(
    overrides: [
      accordAuthProvider.overrideWithValue(
        AccordAuthLoggedIn(
          client: client,
          session: AccordSession(
            server: server,
            token: 'test-token',
            userId: 'u1',
            username: 'alice',
          ),
        ),
      ),
      settingsControllerProvider.overrideWith(_FakeSettingsController.new),
      voiceControllerProvider.overrideWith(_ConnectedVoiceController.new),
      accordMembersControllerProvider('', _spaceId).overrideWith(_FakeMembers.new),
      accordUsersControllerProvider('').overrideWith(
        () => _FakeUsers({
          'u1': AccordUser(id: 'u1', username: 'alice', displayName: 'Alice'),
          'u2': AccordUser(id: 'u2', username: 'bob', displayName: 'Bob'),
        }),
      ),
      voiceStatesControllerProvider('').overrideWith(
        () => _FakeVoiceStates({
          _channelId: {
            'u1': AccordVoiceState(userId: 'u1', channelId: _channelId),
            'u2': AccordVoiceState(
              userId: 'u2',
              channelId: _channelId,
              selfStream: true,
            ),
          },
        }),
      ),
    ],
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(
        body: VoiceChannelView(
          channelId: _channelId,
          spaceId: _spaceId,
          channelName: 'Stage',
          fullScreen: fullScreen,
        ),
      ),
    ),
  );
  return (app: app, client: client);
}

void main() {
  testWidgets(
    'chevron folds the participant strip away and restores it cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final h = _host(fullScreen: false);
      addTearDown(h.client.dispose);

      await tester.pumpWidget(h.app);
      await tester.pump();

      // Bob's stream is spotlighted above the strip containing Alice & Bob.
      expect(find.byKey(const Key('voice-strip-hide')), findsOneWidget);
      expect(find.byKey(const Key('voice-strip-show')), findsNothing);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Bob'), findsNWidgets(2));
      expect(
        tester
            .widget<Padding>(find.byKey(const Key('voice-spotlight-padding')))
            .padding,
        const EdgeInsets.all(8),
      );

      // Folding hides the strip tiles and flips the chevron.
      await tester.tap(find.byKey(const Key('voice-strip-hide')));
      await tester.pump();

      expect(find.byKey(const Key('voice-strip-show')), findsOneWidget);
      expect(find.byKey(const Key('voice-strip-hide')), findsNothing);
      expect(find.text('Alice'), findsNothing);
      expect(find.text('Bob'), findsOneWidget);

      // Tapping again restores the strip.
      await tester.tap(find.byKey(const Key('voice-strip-show')));
      await tester.pump();

      expect(find.byKey(const Key('voice-strip-hide')), findsOneWidget);
      expect(find.byKey(const Key('voice-strip-show')), findsNothing);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Bob'), findsNWidgets(2));
    },
  );

  testWidgets(
    'fullscreen mode runs the spotlighted stream edge-to-edge when strip is folded',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final h = _host(fullScreen: true);
      addTearDown(h.client.dispose);

      await tester.pumpWidget(h.app);
      await tester.pump();

      // Close the chat side panel so the video body owns the full width.
      await tester.tap(find.byTooltip('Hide chat'));
      await tester.pump();

      final spotlightPadding = tester.widget<Padding>(
        find.byKey(const Key('voice-spotlight-padding')),
      );
      expect(spotlightPadding.padding, EdgeInsets.zero);

      final beforeRect = tester.getRect(
        find.byKey(const Key('voice-spotlight-padding')),
      );
      await tester.tap(find.byKey(const Key('voice-strip-hide')));
      await tester.pump();

      final afterRect = tester.getRect(
        find.byKey(const Key('voice-spotlight-padding')),
      );
      expect(afterRect.left, 0);
      expect(afterRect.right, 1000);
      expect(afterRect.height, greaterThan(beforeRect.height));
    },
  );
}
