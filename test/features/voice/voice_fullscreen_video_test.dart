import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/models/accord_session.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/channels/controllers/open_tabs.dart';
import 'package:bonfire/features/channels/models/open_tab.dart';
import 'package:bonfire/features/embed/embed_mode.dart';
import 'package:bonfire/features/events/controllers/connection.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/views/accord_member_list.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/server/models/accord_server.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/spaces/controllers/spaces.dart';
import 'package:bonfire/features/spaces/views/accord_discovery.dart';
import 'package:bonfire/features/spaces/views/accord_home.dart';
import 'package:bonfire/features/updates/controllers/update_controller.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show debugScreenShareCapturesApp;
import 'package:bonfire/features/voice/views/voice_pip_overlay.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart'
    show Participant, Track, TrackPublication, TrackSource, VideoTrack;

class _FakeVideoTrack implements VideoTrack {
  _FakeVideoTrack(this.label);

  final String label;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTrackPublication implements TrackPublication<Track> {
  _FakeTrackPublication({
    required this.source,
    required this.muted,
    this.track,
  });

  @override
  final TrackSource source;

  @override
  final bool muted;

  @override
  final Track? track;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeParticipant implements Participant<TrackPublication<Track>> {
  _FakeParticipant(this.videoTrackPublications);

  @override
  final List<TrackPublication<Track>> videoTrackPublications;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVoiceSession extends VoiceSession {
  _FakeVoiceSession({
    this.localCamera,
    this.localScreen,
    this.remoteCameras = const {},
    this.remoteScreens = const {},
  });

  final VideoTrack? localCamera;
  final VideoTrack? localScreen;
  final Map<String, VideoTrack> remoteCameras;
  final Map<String, VideoTrack> remoteScreens;

  @override
  VideoTrack? get localCameraTrack => localCamera;

  @override
  VideoTrack? get localScreenTrack => localScreen;

  @override
  VideoTrack? remoteCameraTrack(String userId) => remoteCameras[userId];

  @override
  VideoTrack? remoteScreenTrack(String userId) => remoteScreens[userId];

  @override
  bool isWatchingStream(String userId) => remoteScreens.containsKey(userId);
}

class _StubVoiceController extends VoiceController {
  _StubVoiceController(this._initial, {VoiceSession? session})
    : _fakeSession = session;

  final VoiceConnection _initial;
  final VoiceSession? _fakeSession;

  @override
  VoiceConnection build() {
    debugSession = _fakeSession;
    return _initial;
  }

  @override
  Future<void> join(String channelId, String? spaceId) async {}

  @override
  Future<void> leave() async {
    state = const VoiceConnection();
  }
}

class _FakeVoiceStates extends VoiceStatesController {
  _FakeVoiceStates(this._seed);

  final Map<String, Map<String, AccordVoiceState>> _seed;

  @override
  Map<String, Map<String, AccordVoiceState>> build(String serverKey) => _seed;
}

class _FakeSettings extends SettingsController {
  _FakeSettings({this.channelListWidth = AccordSettings.defaultChannelListWidth});

  final double channelListWidth;

  @override
  AccordSettings build() => AccordSettings(
    autoUpdateCheck: false,
    channelListWidth: channelListWidth,
  );
}

class _FakeAuth extends AccordAuth {
  _FakeAuth(this._initial, {AccordClient? client, this.serverKey})
    : _client = client;

  final AccordAuthState _initial;
  final AccordClient? _client;
  final String? serverKey;

  @override
  AccordAuthState build() => _initial;

  @override
  AccordClient? clientForKey(String key) => key == serverKey ? _client : null;
}

class _FakeTabs extends OpenTabsController {
  _FakeTabs(this._initial);

  final OpenTabsState _initial;

  @override
  OpenTabsState build() => _initial;
}

class _FakeUpdates extends UpdateController {
  @override
  Future<void> maybeCheckOnStartup() async {}
}

class _FakeChannels extends AccordChannelsController {
  _FakeChannels(this._seed);

  final List<AccordChannel> _seed;

  @override
  List<AccordChannel>? build(String serverKey, String spaceId) => _seed;
}

class _FakeMembers extends AccordMembersController {
  _FakeMembers(this._seed);

  final Map<String, AccordMember> _seed;

  @override
  Map<String, AccordMember>? build(String serverKey, String spaceId) => _seed;
}

class _FakeGateway implements GatewayConnection {
  final _messages = StreamController<String>();

  @override
  Future<void> get ready => Future.value();

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void sendText(String text) {}

  @override
  Future<void> close([int? code, String? reason]) => _messages.close();

  @override
  int? closeCode;

  @override
  String? closeReason;
}

/// Records widget State lifecycles so tests can prove a tile's renderer moved
/// between layouts via its GlobalKey rather than being disposed and recreated.
class _LifecycleTracker {
  final Map<String, int> mounts = {};
  final Map<String, int> disposes = {};
}

class _RendererProbe extends StatefulWidget {
  const _RendererProbe({required this.label, required this.tracker});

  final String label;
  final _LifecycleTracker tracker;

  @override
  State<_RendererProbe> createState() => _RendererProbeState();
}

class _RendererProbeState extends State<_RendererProbe> {
  @override
  void initState() {
    super.initState();
    widget.tracker.mounts[widget.label] =
        (widget.tracker.mounts[widget.label] ?? 0) + 1;
  }

  @override
  void dispose() {
    widget.tracker.disposes[widget.label] =
        (widget.tracker.disposes[widget.label] ?? 0) + 1;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(child: Text(widget.label));
}

Future<void> _settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _doubleTap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('activeVideoTrackOf (live track filtering)', () {
    test('returns unmuted track matching source and ignores muted tracks', () {
      final cam = _FakeVideoTrack('cam');
      final screen = _FakeVideoTrack('screen');

      final live = _FakeParticipant([
        _FakeTrackPublication(
          source: TrackSource.camera,
          muted: false,
          track: cam,
        ),
        _FakeTrackPublication(
          source: TrackSource.screenShareVideo,
          muted: false,
          track: screen,
        ),
      ]);
      expect(activeVideoTrackOf(live, TrackSource.camera), same(cam));
      expect(
        activeVideoTrackOf(live, TrackSource.screenShareVideo),
        same(screen),
      );

      final muted = _FakeParticipant([
        _FakeTrackPublication(
          source: TrackSource.camera,
          muted: true,
          track: cam,
        ),
      ]);
      expect(activeVideoTrackOf(muted, TrackSource.camera), isNull);
      expect(activeVideoTrackOf(null, TrackSource.camera), isNull);
    });
  });

  group('selectPipVideoTrack (live track driven PiP)', () {
    test('picks live tracks even when voice-state flags are false', () {
      final remoteCam = _FakeVideoTrack('remote-cam');
      final remoteScreen = _FakeVideoTrack('remote-screen');
      final localCam = _FakeVideoTrack('local-cam');
      final localScreen = _FakeVideoTrack('local-screen');

      final states = [
        AccordVoiceState(
          userId: 'u1',
          channelId: 'c1',
          selfVideo: false,
          selfStream: false,
        ),
        AccordVoiceState(
          userId: 'u2',
          channelId: 'c1',
          selfVideo: false,
          selfStream: false,
        ),
      ];

      expect(
        selectPipVideoTrack(
          session: _FakeVoiceSession(remoteCameras: {'u2': remoteCam}),
          myId: 'u1',
          states: states,
        ),
        same(remoteCam),
      );
      expect(
        selectPipVideoTrack(
          session: _FakeVoiceSession(
            remoteCameras: {'u2': remoteCam},
            remoteScreens: {'u2': remoteScreen},
          ),
          myId: 'u1',
          states: states,
        ),
        same(remoteScreen),
      );
      expect(
        selectPipVideoTrack(
          session: _FakeVoiceSession(
            localCamera: localCam,
            remoteScreens: {'u2': remoteScreen},
          ),
          myId: 'u1',
          states: states,
        ),
        same(localCam),
      );
      // Desktop PiP previews our own screen share; mobile suppresses it to
      // avoid a mirror feedback loop (covered by mobile_screen_share_card_test).
      debugScreenShareCapturesApp = false;
      addTearDown(() => debugScreenShareCapturesApp = null);
      expect(
        selectPipVideoTrack(
          session: _FakeVoiceSession(
            localCamera: localCam,
            localScreen: localScreen,
          ),
          myId: 'u1',
          states: states,
        ),
        same(localScreen),
      );
    });
  });

  testWidgets(
    'video tiles follow live tracks even when selfVideo/selfStream flags lag',
    (tester) async {
      final cam = _FakeVideoTrack('remote-cam');
      final screen = _FakeVideoTrack('remote-screen');
      final session = _FakeVoiceSession(
        remoteCameras: {'u2': cam},
        remoteScreens: {'u2': screen},
      );
      final voice = _StubVoiceController(
        const VoiceConnection(channelId: 'c1', spaceId: 's1'),
        session: session,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
            settingsControllerProvider.overrideWith(
            () => _FakeSettings(channelListWidth: 280),
          ),
            voiceControllerProvider.overrideWith(() => voice),
            voiceStatesControllerProvider('').overrideWith(
              () => _FakeVoiceStates({
                'c1': {
                  'u2': AccordVoiceState(
                    userId: 'u2',
                    channelId: 'c1',
                    selfVideo: false,
                    selfStream: false,
                  ),
                },
              }),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: VoiceChannelView(
                channelId: 'c1',
                spaceId: 's1',
                channelName: 'Lounge',
                videoBuilder: (track, isScreen) => Text(
                  '${(track as _FakeVideoTrack).label}:${isScreen ? 'screen' : 'cam'}',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('remote-cam:cam'), findsOneWidget);
      expect(find.text('remote-screen:screen'), findsOneWidget);
    },
  );

  testWidgets(
    'moving tiles between grid and spotlight keeps their renderers mounted',
    (tester) async {
      final tracker = _LifecycleTracker();
      final cam1 = _FakeVideoTrack('cam-1');
      final cam2 = _FakeVideoTrack('cam-2');
      final session = _FakeVoiceSession(
        remoteCameras: {'u1': cam1, 'u2': cam2},
      );
      final voice = _StubVoiceController(
        const VoiceConnection(channelId: 'c1', spaceId: 's1'),
        session: session,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
            settingsControllerProvider.overrideWith(
            () => _FakeSettings(channelListWidth: 280),
          ),
            voiceControllerProvider.overrideWith(() => voice),
            voiceStatesControllerProvider('').overrideWith(
              () => _FakeVoiceStates({
                'c1': {
                  'u1': AccordVoiceState(userId: 'u1', channelId: 'c1'),
                  'u2': AccordVoiceState(userId: 'u2', channelId: 'c1'),
                },
              }),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: VoiceChannelView(
                channelId: 'c1',
                spaceId: 's1',
                channelName: 'Lounge',
                videoBuilder: (track, _) => _RendererProbe(
                  label: (track as _FakeVideoTrack).label,
                  tracker: tracker,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(GridView), findsOneWidget);
      expect(tracker.mounts, {'cam-1': 1, 'cam-2': 1});
      expect(tracker.disposes, isEmpty);

      // Double-tap moves cam-1 into spotlight and cam-2 into the bottom strip.
      await _doubleTap(tester, find.text('cam-1'));
      expect(find.byType(GridView), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
      expect(tracker.mounts, {'cam-1': 1, 'cam-2': 1});
      expect(tracker.disposes, isEmpty);

      // Double-tap again restores the grid without rebuilding either renderer.
      await _doubleTap(tester, find.text('cam-1'));
      expect(find.byType(GridView), findsOneWidget);
      expect(tracker.mounts, {'cam-1': 1, 'cam-2': 1});
      expect(tracker.disposes, isEmpty);
    },
  );

  testWidgets(
    'pushed full-screen route stops underlying renderers and PiP until popped',
    (tester) async {
      final cam = _FakeVideoTrack('live-cam');
      final session = _FakeVoiceSession(remoteCameras: {'u2': cam});
      final voice = _StubVoiceController(
        const VoiceConnection(channelId: 'c1', spaceId: 's1'),
        session: session,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
            settingsControllerProvider.overrideWith(
            () => _FakeSettings(channelListWidth: 280),
          ),
            voiceControllerProvider.overrideWith(() => voice),
            voiceStatesControllerProvider('').overrideWith(
              () => _FakeVoiceStates({
                'c1': {'u2': AccordVoiceState(userId: 'u2', channelId: 'c1')},
              }),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(AppThemePreset.dark),
            home: Scaffold(
              body: Stack(
                children: [
                  Column(
                    children: [
                      Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showFullScreenVoice(
                            context,
                            channelId: 'dm1',
                            spaceId: null,
                            channelName: 'Bob',
                          ),
                          child: const Text('Push full screen'),
                        ),
                      ),
                      Expanded(
                        child: VoiceChannelView(
                          channelId: 'c1',
                          spaceId: 's1',
                          channelName: 'Lounge',
                          videoBuilder: (track, _) =>
                              Text((track as _FakeVideoTrack).label),
                        ),
                      ),
                    ],
                  ),
                  VoicePipOverlay(
                    shownChannelId: 'other',
                    onOpen: (_, _) {},
                    previewBuilder: () => const ColoredBox(color: Colors.blue),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(voiceFullScreenOpen.value, 0);
      expect(find.text('live-cam'), findsOneWidget);
      expect(find.byIcon(Icons.open_in_full), findsOneWidget);

      await tester.tap(find.text('Push full screen'));
      await _settleFrames(tester);

      expect(voiceFullScreenOpen.value, 1);
      expect(find.text('live-cam', skipOffstage: false), findsNothing);
      expect(
        find.byIcon(Icons.open_in_full, skipOffstage: false),
        findsNothing,
      );

      await tester.tap(find.byTooltip('Exit full screen'));
      await _settleFrames(tester);

      expect(voiceFullScreenOpen.value, 0);
      expect(find.text('live-cam'), findsOneWidget);
      expect(find.byIcon(Icons.open_in_full), findsOneWidget);
    },
  );

  group('AccordHomeScreen in-place voice full screen', () {
    Future<({Element voiceElement, Future<void> Function() dispose})> mountHome(
      WidgetTester tester, {
      required Size size,
    }) async {
      final session = AccordSession(
        server: AccordServer.fromBaseUrl('https://accord.example.test'),
        token: 'test-token',
        userId: 'u1',
        username: 'alice',
      );
      final gateway = _FakeGateway();
      final client = AccordClient(
        connectionFactory: (_) => gateway,
        baseUrl: session.server.baseUrl,
        httpClient: MockClient((_) async => http.Response('{"data":[]}', 200)),
      );
      final space = AccordSpace(id: 's1', name: 'General');
      final voiceChannel = AccordChannel(
        id: 'v1',
        name: 'Lounge',
        type: 'voice',
      );
      final tab = OpenTab(
        channelId: 'v1',
        spaceId: 's1',
        serverKey: session.key,
        name: 'Lounge',
      );
      final voice = _StubVoiceController(
        VoiceConnection(channelId: 'v1', spaceId: 's1', serverKey: session.key),
      );

      final container = ProviderContainer(
        overrides: [
          embedModeProvider.overrideWithValue(false),
          accordAuthProvider.overrideWith(
            () => _FakeAuth(
              AccordAuthLoggedIn(client: client, session: session),
              client: client,
              serverKey: session.key,
            ),
          ),
          settingsControllerProvider.overrideWith(
            () => _FakeSettings(channelListWidth: 280),
          ),
          openTabsControllerProvider.overrideWith(
            () => _FakeTabs(OpenTabsState(tabs: [tab], activeKey: tab.key)),
          ),
          updateControllerProvider.overrideWith(_FakeUpdates.new),
          accordDiscoveryBrowseProvider.overrideWithValue(
            ({required masterUrl, required query, required tag}) async =>
                RestResult.success(200, []),
          ),
          accordChannelsControllerProvider(
            session.key,
            's1',
          ).overrideWith(() => _FakeChannels([voiceChannel])),
          accordMembersControllerProvider(session.key, 's1').overrideWith(
            () => _FakeMembers({
              'u1': AccordMember(
                userId: 'u1',
                user: AccordUser(id: 'u1', username: 'alice'),
              ),
            }),
          ),
          voiceControllerProvider.overrideWith(() => voice),
          voiceStatesControllerProvider(session.key).overrideWith(
            () => _FakeVoiceStates({
              'v1': {'u1': AccordVoiceState(userId: 'u1', channelId: 'v1')},
            }),
          ),
        ],
      );

      final connections = container.read(connectionsControllerProvider.notifier);
      connections.register(session, status: ConnectionStatus.ready);
      connections.setActive(session.key);
      connections.setSpaces(session.key, [space], authoritative: true);
      container.read(spacesControllerProvider.notifier).setSpaces([space]);
      container
          .read(spacesLoadFailedProvider(session.key).notifier)
          .set(false);

      final router = GoRouter(
        initialLocation: '/spaces',
        routes: [
          GoRoute(
            path: '/spaces',
            builder: (_, _) => const Scaffold(body: AccordHomeScreen()),
          ),
        ],
      );

      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: buildAppTheme(AppThemePreset.dark),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      Future<void> dispose() async {
        await setVoiceViewExpanded(false);
        await tester.pumpWidget(const SizedBox.shrink());
        router.dispose();
        container.dispose();
        await client.dispose();
        await tester.binding.setSurfaceSize(null);
      }

      return (
        voiceElement: tester.element(find.byType(VoiceChannelView)),
        dispose: dispose,
      );
    }

    testWidgets(
      'wide layout keeps VoiceChannelView mounted and stays in full screen',
      (tester) async {
        final handle = await mountHome(tester, size: const Size(1280, 800));
        addTearDown(handle.dispose);

        expect(find.byType(AccordMemberList), findsOneWidget);
        expect(find.byTooltip('Direct messages'), findsOneWidget);

        await tester.tap(find.byKey(const Key('voice-full-screen')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Regression guard: keying the message area prevents rebuilding and
        // disposing VoiceChannelView, which previously exited full screen
        // immediately on the next microtask.
        expect(voiceViewExpanded.value, isTrue);
        expect(
          tester.element(find.byType(VoiceChannelView)),
          same(handle.voiceElement),
        );
        expect(find.byType(AccordMemberList), findsNothing);
        expect(find.byTooltip('Direct messages'), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(voiceViewExpanded.value, isFalse);
        expect(
          tester.element(find.byType(VoiceChannelView)),
          same(handle.voiceElement),
        );
        expect(find.byType(AccordMemberList), findsOneWidget);
        expect(find.byTooltip('Direct messages'), findsOneWidget);
      },
    );

    testWidgets(
      'medium layout freezes layout when widening during full screen',
      (tester) async {
        final handle = await mountHome(tester, size: const Size(900, 800));
        addTearDown(handle.dispose);

        await tester.tap(find.byKey(const Key('voice-full-screen')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(voiceViewExpanded.value, isTrue);

        // Simulates the desktop window growing past the wide breakpoint when
        // entering OS full screen: the voice view element must not rebuild.
        await tester.binding.setSurfaceSize(const Size(1400, 900));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(voiceViewExpanded.value, isTrue);
        expect(
          tester.element(find.byType(VoiceChannelView)),
          same(handle.voiceElement),
        );
      },
    );

    testWidgets(
      'compact layout hides top chrome in full screen and back exits it',
      (tester) async {
        final handle = await mountHome(tester, size: const Size(400, 800));
        addTearDown(handle.dispose);

        expect(find.byTooltip('Channels'), findsOneWidget);

        await tester.tap(find.byKey(const Key('voice-full-screen')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(voiceViewExpanded.value, isTrue);
        expect(find.byTooltip('Channels'), findsNothing);
        expect(
          tester.element(find.byType(VoiceChannelView)),
          same(handle.voiceElement),
        );

        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(voiceViewExpanded.value, isFalse);
        expect(find.byTooltip('Channels'), findsOneWidget);
        expect(
          tester.element(find.byType(VoiceChannelView)),
          same(handle.voiceElement),
        );
      },
    );
  });
}
