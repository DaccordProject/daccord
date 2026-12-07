import 'dart:convert';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/events/controllers/presence.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/views/stage_view.dart';
import 'package:bonfire/features/voice/views/voice_bar.dart';
import 'package:bonfire/features/voice/views/voice_moderation_menu.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSession extends VoiceSession {
  final micToggles = <bool>[];
  final cameraToggles = <bool>[];
  final screenToggles = <bool>[];

  @override
  String? get micError => null;

  @override
  String? get lastError => null;

  @override
  Future<String?> setMicEnabled(bool enabled) async {
    micToggles.add(enabled);
    return null;
  }

  @override
  Future<void> setCameraEnabled(
    bool enabled, {
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    String? deviceId,
  }) async {
    cameraToggles.add(enabled);
  }

  @override
  Future<bool> setScreenShareEnabled(
    bool enabled, {
    String? sourceId,
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    bool motionPriority = true,
    bool withAudio = false,
  }) async {
    screenToggles.add(enabled);
    return true;
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> dispose() async {}
}

class _FakeAccordAuth extends AccordAuth {
  _FakeAccordAuth(this._client, this._initial);
  final AccordClient _client;
  final AccordAuthState _initial;

  @override
  AccordAuthState build() => _initial;

  @override
  AccordClient? clientForKey(String key) => _client;
}

class _ActiveConnections extends ConnectionsController {
  @override
  ConnectionsState build() => const ConnectionsState(activeKey: '');
}

class _FakeSettings extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

class _FixedVoiceController extends VoiceController {
  _FixedVoiceController(this._initial);
  final VoiceConnection _initial;

  @override
  VoiceConnection build() => _initial;
}

class _MutableVoiceStates extends VoiceStatesController {
  _MutableVoiceStates(this._seed);
  final Map<String, Map<String, AccordVoiceState>> _seed;

  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => _seed;
}

class _Spaces extends SpacesController {
  _Spaces(this._spaces);
  final List<AccordSpace> _spaces;

  @override
  List<AccordSpace>? build() => _spaces;
}

class _Channels extends AccordChannelsController {
  _Channels(this._channels);
  final List<AccordChannel> _channels;

  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => _channels;
}

class _Members extends AccordMembersController {
  _Members(this._members);
  final Map<String, AccordMember> _members;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) =>
      _members;
}

class _Users extends AccordUsersController {
  _Users(this._users);
  final Map<String, AccordUser> _users;

  @override
  Map<String, AccordUser> build(String serverKey) => _users;

  @override
  void ensure(String userId) {}
}

class _EmptyPresence extends PresenceController {
  @override
  PresenceMap build(String serverKey) => const PresenceMap();
}

AccordVoiceState _vs(
  String userId, {
  String channelId = 'stage-1',
  bool suppress = true,
  String? hand,
}) => AccordVoiceState(
  userId: userId,
  spaceId: 's1',
  channelId: channelId,
  sessionId: 'sess-$userId',
  suppress: suppress,
  requestToSpeakTimestamp: hand,
);

void main() {
  setUp(() => soundManager.enabled = false);
  tearDown(() => soundManager.enabled = true);

  Widget buildHost({
    required Widget child,
    required Map<String, AccordVoiceState> states,
    VoiceConnection voice = const VoiceConnection(),
    List<http.Request>? requests,
    String selfId = 'u-self',
    String ownerId = 'u-owner',
    List<AccordRole> roles = const [],
    Map<String, AccordMember> members = const {},
    Map<String, AccordUser> users = const {},
    List<AccordChannel>? channels,
    _MutableVoiceStates? statesController,
  }) {
    final server = AccordServer.fromBaseUrl('https://accord.example.test');
    final client = AccordClient(
      token: 'test-token',
      tokenType: 'Bearer',
      baseUrl: server.baseUrl,
      gatewayUrl: server.gatewayUrl,
      cdnUrl: server.cdnUrl,
      httpClient: MockClient((request) async {
        requests?.add(request);
        if (request.method == 'PATCH') {
          return http.Response(
            jsonEncode({
              'data': {
                'user_id': selfId,
                'space_id': 's1',
                'channel_id': 'stage-1',
                'session_id': 'sess-$selfId',
                'suppress': true,
              },
            }),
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

    final loggedIn = AccordAuthLoggedIn(
      client: client,
      session: AccordSession(
        server: server,
        token: 'test-token',
        userId: selfId,
        username: 'self',
      ),
    );
    final stageChannels =
        channels ??
        [
          AccordChannel(
            id: 'stage-1',
            type: 'stage',
            spaceId: 's1',
            name: 'Town Hall',
            topic: 'Quarterly Q&A',
          ),
          AccordChannel(id: 'voice-2', type: 'voice', spaceId: 's1', name: 'Lounge'),
        ];

    return ProviderScope(
      overrides: [
        accordAuthProvider.overrideWith(() => _FakeAccordAuth(client, loggedIn)),
        connectionsControllerProvider.overrideWith(_ActiveConnections.new),
        settingsControllerProvider.overrideWith(_FakeSettings.new),
        voiceControllerProvider.overrideWith(() => _FixedVoiceController(voice)),
        voiceStatesControllerProvider('').overrideWith(
          () => statesController ?? _MutableVoiceStates({'stage-1': states}),
        ),
        presenceControllerProvider('').overrideWith(_EmptyPresence.new),
        spacesControllerProvider.overrideWith(
          () => _Spaces([
            AccordSpace(id: 's1', ownerId: ownerId, roles: roles),
          ]),
        ),
        accordChannelsControllerProvider('', 's1').overrideWith(
          () => _Channels(stageChannels),
        ),
        accordMembersControllerProvider('', 's1').overrideWith(
          () => _Members(members),
        ),
        accordUsersControllerProvider('').overrideWith(() => _Users(users)),
      ],
      child: MaterialApp(
        theme: buildAppTheme(AppThemePreset.dark),
        home: Scaffold(body: child),
      ),
    );
  }

  group('Stage lobby', () {
    testWidgets('shows stage icon, topic, audience chip, and Join Stage button', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        buildHost(
          states: {'u-speaker': _vs('u-speaker', suppress: false)},
          users: {'u-speaker': AccordUser(id: 'u-speaker', username: 'host')},
          child: const VoiceChannelView(
            channelId: 'stage-1',
            spaceId: 's1',
            channelName: 'Town Hall',
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.podcasts), findsAtLeastNWidgets(1));
      expect(find.text('Join Stage'), findsOneWidget);
      expect(find.text('You join the audience'), findsOneWidget);
      expect(find.text('Quarterly Q&A'), findsOneWidget);
      expect(find.text('Microphone will be live'), findsNothing);
    });
  });

  group('Connected StageView and controls', () {
    testWidgets('audience member sees speakers + audience once, raises/lowers hand, and loses camera', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final requests = <http.Request>[];
      final statesCtrl = _MutableVoiceStates({
        'stage-1': {
          'u-speaker': _vs('u-speaker', suppress: false),
          'u-self': _vs('u-self', suppress: true),
        },
      });
      await tester.pumpWidget(
        buildHost(
          states: const {},
          statesController: statesCtrl,
          voice: const VoiceConnection(
            channelId: 'stage-1',
            spaceId: 's1',
            serverKey: '',
            sessionState: VoiceSessionState.connected,
            suppressed: true,
            stage: true,
          ),
          requests: requests,
          users: {
            'u-speaker': AccordUser(id: 'u-speaker', displayName: 'Alice'),
            'u-self': AccordUser(id: 'u-self', displayName: 'Me'),
          },
          child: const VoiceChannelView(
            channelId: 'stage-1',
            spaceId: 's1',
            channelName: 'Town Hall',
          ),
        ),
      );
      await tester.pump();

      // Speakers and audience render cleanly without recursive nesting.
      expect(find.byKey(const Key('stage-topic')), findsOneWidget);
      expect(find.text('SPEAKERS — 1'), findsOneWidget);
      expect(find.text('AUDIENCE — 1'), findsOneWidget);
      expect(find.byType(StageAudiencePanel), findsOneWidget);

      // Camera and screen share are hidden for audience; mic explains stage audience.
      expect(find.byTooltip('Camera'), findsNothing);
      expect(find.byTooltip('Screen share'), findsNothing);
      expect(find.byTooltip(stageAudienceReason), findsOneWidget);

      // Raise hand sends PATCH /spaces/s1/voice-states/@me {request_to_speak: true}.
      expect(find.byTooltip('Raise hand to speak'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stage-action')));
      await tester.pumpAndSettle();
      expect(requests.last.method, 'PATCH');
      expect(requests.last.url.path, endsWith('/spaces/s1/voice-states/@me'));
      expect(jsonDecode(requests.last.body), {'request_to_speak': true});

      // Gateway update sets timestamp -> button flips to Lower hand.
      statesCtrl.upsert(_vs('u-self', suppress: true, hand: '2026-10-24T10:00:00Z'));
      await tester.pump();
      expect(find.byTooltip('Lower hand'), findsOneWidget);
      expect(find.text('1 raised'), findsOneWidget);

      await tester.tap(find.byKey(const Key('stage-action')));
      await tester.pumpAndSettle();
      expect(jsonDecode(requests.last.body), {'request_to_speak': false});

      // Promoting self to speaker shows snackbar and switches control bar to speaker controls.
      statesCtrl.upsert(_vs('u-self', suppress: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('You’re on stage — you can speak now.'), findsOneWidget);
      expect(find.byTooltip('Move to audience'), findsOneWidget);
      expect(find.byTooltip('Camera'), findsOneWidget);

      // Speaker can leave the stage back to audience.
      await tester.tap(find.byKey(const Key('stage-action')));
      await tester.pumpAndSettle();
      expect(jsonDecode(requests.last.body), {'suppress': true});
    });

    testWidgets('hides raise-hand control when channel denies speak permission', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final roles = [
        AccordRole(
          id: 'everyone',
          position: 0,
          permissions: [AccordPermission.speak],
        ),
      ];
      final channels = [
        AccordChannel(
          id: 'stage-1',
          type: 'stage',
          spaceId: 's1',
          name: 'Town Hall',
          permissionOverwrites: [
            AccordPermissionOverwrite(
              id: 'everyone',
              type: 'role',
              deny: [AccordPermission.speak],
            ),
          ],
        ),
      ];
      await tester.pumpWidget(
        buildHost(
          states: {'u-self': _vs('u-self', suppress: true)},
          voice: const VoiceConnection(
            channelId: 'stage-1',
            spaceId: 's1',
            serverKey: '',
            sessionState: VoiceSessionState.connected,
            suppressed: true,
            stage: true,
          ),
          roles: roles,
          channels: channels,
          members: {'u-self': AccordMember(userId: 'u-self')},
          child: const VoiceChannelView(
            channelId: 'stage-1',
            spaceId: 's1',
            channelName: 'Town Hall',
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('stage-action')), findsNothing);
    });
  });

  group('Stage moderator role hierarchy and channel overwrites', () {
    testWidgets('moderator invites lower-ranked raised hand but not higher-ranked peer', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final requests = <http.Request>[];
      final roles = [
        AccordRole(id: 'everyone', position: 0),
        AccordRole(
          id: 'mod',
          position: 5,
          permissions: [AccordPermission.muteMembers],
        ),
        AccordRole(id: 'admin', position: 10),
      ];
      await tester.pumpWidget(
        buildHost(
          states: {
            'u-low': _vs(
              'u-low',
              suppress: true,
              hand: '2026-10-24T10:00:00Z',
            ),
            'u-high': _vs(
              'u-high',
              suppress: true,
              hand: '2026-10-24T10:01:00Z',
            ),
            'u-speaker': _vs('u-speaker', suppress: false),
          },
          requests: requests,
          roles: roles,
          members: {
            'u-self': AccordMember(userId: 'u-self', roles: ['mod']),
            'u-low': AccordMember(userId: 'u-low'),
            'u-high': AccordMember(userId: 'u-high', roles: ['admin']),
            'u-speaker': AccordMember(userId: 'u-speaker'),
          },
          users: {
            'u-low': AccordUser(id: 'u-low', displayName: 'Listener'),
            'u-high': AccordUser(id: 'u-high', displayName: 'SeniorAdmin'),
            'u-speaker': AccordUser(id: 'u-speaker', displayName: 'Speaker'),
          },
          child: const Column(
            children: [
              StageAudiencePanel(channelId: 'stage-1', spaceId: 's1'),
              VoiceModerationPanel(
                serverKey: '',
                spaceId: 's1',
                channelId: 'stage-1',
                userId: 'u-speaker',
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      // Invite appears on lower-ranked u-low, but NOT on higher-ranked u-high.
      final lowChip = find.byKey(const ValueKey('stage-audience-u-low'));
      final highChip = find.byKey(const ValueKey('stage-audience-u-high'));
      expect(
        find.descendant(of: lowChip, matching: find.text('Invite')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: highChip, matching: find.text('Invite')),
        findsNothing,
      );

      await tester.tap(
        find.descendant(of: lowChip, matching: find.text('Invite')),
      );
      await tester.pumpAndSettle();
      expect(requests.last.method, 'PATCH');
      expect(
        requests.last.url.path,
        endsWith('/spaces/s1/voice-states/u-low'),
      );
      expect(jsonDecode(requests.last.body), {'suppress': false});

      // Moderation panel demotes active speaker back to audience.
      expect(find.text('Move to Audience'), findsOneWidget);
      await tester.tap(find.text('Move to Audience'));
      await tester.pumpAndSettle();
      expect(
        requests.last.url.path,
        endsWith('/spaces/s1/voice-states/u-speaker'),
      );
      expect(jsonDecode(requests.last.body), {'suppress': true});
    });

    testWidgets('channel overwrite denying mute_members hides stage moderator actions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final roles = [
        AccordRole(id: 'everyone', position: 0),
        AccordRole(
          id: 'mod',
          position: 5,
          permissions: [AccordPermission.muteMembers],
        ),
      ];
      final channels = [
        AccordChannel(
          id: 'stage-1',
          type: 'stage',
          spaceId: 's1',
          name: 'Town Hall',
          permissionOverwrites: [
            AccordPermissionOverwrite(
              id: 'mod',
              type: 'role',
              deny: [AccordPermission.muteMembers],
            ),
          ],
        ),
      ];
      await tester.pumpWidget(
        buildHost(
          states: {
            'u-low': _vs(
              'u-low',
              suppress: true,
              hand: '2026-10-24T10:00:00Z',
            ),
          },
          roles: roles,
          channels: channels,
          members: {
            'u-self': AccordMember(userId: 'u-self', roles: ['mod']),
            'u-low': AccordMember(userId: 'u-low'),
          },
          users: {'u-low': AccordUser(id: 'u-low', displayName: 'Listener')},
          child: const StageAudiencePanel(channelId: 'stage-1', spaceId: 's1'),
        ),
      );
      await tester.pump();

      expect(find.text('Invite'), findsNothing);
    });
  });

  group('Responsive mobile stage layout', () {
    testWidgets('portrait mobile layout renders stage controls and touch-friendly raised-hand queue cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final requests = <http.Request>[];
      await tester.pumpWidget(
        buildHost(
          ownerId: 'u-self',
          requests: requests,
          states: {
            'u-self': _vs('u-self', suppress: true),
            'u-raised': _vs(
              'u-raised',
              suppress: true,
              hand: '2026-10-24T10:00:00Z',
            ),
            'u-quiet': _vs('u-quiet', suppress: true),
          },
          voice: const VoiceConnection(
            channelId: 'stage-1',
            spaceId: 's1',
            serverKey: '',
            sessionState: VoiceSessionState.connected,
            suppressed: true,
            stage: true,
          ),
          users: {
            'u-self': AccordUser(id: 'u-self', displayName: 'Host'),
            'u-raised': AccordUser(id: 'u-raised', displayName: 'Asker'),
            'u-quiet': AccordUser(id: 'u-quiet', displayName: 'Listener'),
          },
          child: const VoiceChannelView(
            channelId: 'stage-1',
            spaceId: 's1',
            channelName: 'Town Hall',
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('No one is on stage yet.'), findsOneWidget);
      expect(find.text('AUDIENCE — 3'), findsOneWidget);
      expect(find.text('1 raised'), findsOneWidget);

      // Mobile raised-hand row renders a touch-friendly FilledButton Invite.
      final raisedRow = find.byKey(const ValueKey('stage-audience-u-raised'));
      final inviteButton = find.descendant(
        of: raisedRow,
        matching: find.widgetWithText(FilledButton, 'Invite'),
      );
      expect(inviteButton, findsOneWidget);

      await tester.tap(inviteButton);
      await tester.pumpAndSettle();
      expect(requests.last.method, 'PATCH');
      expect(
        requests.last.url.path,
        endsWith('/spaces/s1/voice-states/u-raised'),
      );
      expect(jsonDecode(requests.last.body), {'suppress': false});

      // Moderator in audience sees "Speak on stage" control button.
      expect(find.byTooltip('Speak on stage'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stage-action')));
      await tester.pumpAndSettle();
      expect(
        requests.last.url.path,
        endsWith('/spaces/s1/voice-states/@me'),
      );
      expect(jsonDecode(requests.last.body), {'suppress': false});
    });
  });

  group('VoiceBar and VoiceController stage suppression', () {
    testWidgets('VoiceBar hides camera/screen-share and explains audience status on stage', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildHost(
          states: const {},
          voice: const VoiceConnection(
            channelId: 'stage-1',
            spaceId: 's1',
            serverKey: '',
            sessionState: VoiceSessionState.connected,
            suppressed: true,
            stage: true,
          ),
          child: const VoiceBar(showAudioControls: true),
        ),
      );
      await tester.pump();

      expect(find.byTooltip(stageAudienceReason), findsOneWidget);
      expect(find.byTooltip('Camera'), findsNothing);
      expect(find.byTooltip('Screen share'), findsNothing);
    });

    test('VoiceController clears camera/screen and blocks publishing when demoted to stage audience', () async {
      final session = _FakeSession();
      final container = ProviderContainer(
        overrides: [
          settingsControllerProvider.overrideWith(_FakeSettings.new),
          voiceControllerProvider.overrideWith(
            () => _FixedVoiceController(
              const VoiceConnection(
                channelId: 'stage-1',
                spaceId: 's1',
                serverKey: '',
                sessionState: VoiceSessionState.connected,
                selfVideo: true,
                selfStream: true,
                suppressed: false,
                stage: true,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(voiceControllerProvider.notifier);
      ctrl.debugSession = session;

      ctrl.applyServerFlags(_vs('u-self', suppress: true));

      final afterDemote = container.read(voiceControllerProvider);
      expect(afterDemote.suppressed, isTrue);
      expect(afterDemote.selfVideo, isFalse);
      expect(afterDemote.selfStream, isFalse);
      expect(afterDemote.error, stageAudienceReason);
      expect(session.micToggles, [false]);
      expect(session.cameraToggles, [false]);
      expect(session.screenToggles, [false]);

      // Trying to turn camera or screen share back on while in audience is blocked.
      await ctrl.toggleVideo();
      await ctrl.toggleScreenShare();
      expect(container.read(voiceControllerProvider).selfVideo, isFalse);
      expect(container.read(voiceControllerProvider).selfStream, isFalse);
      expect(session.cameraToggles, [false]);
      expect(session.screenToggles, [false]);
    });
  });
}
