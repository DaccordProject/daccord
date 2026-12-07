import 'package:accordkit/accordkit.dart' show AccordVoiceState;
import 'package:bonfire/features/authentication/models/accord_auth_state.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/views/voice_view.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart'
    show RemoteTrackPublication, TrackSource;

/// A fake LiveKit [RemoteTrackPublication] recording subscribe/unsubscribe
/// toggles without needing a native WebRTC room.
class _FakePublication extends Fake implements RemoteTrackPublication {
  _FakePublication(this.source, {bool subscribed = false})
    : _subscribed = subscribed;

  @override
  final TrackSource source;

  bool _subscribed;
  int subscribeCalls = 0;
  int unsubscribeCalls = 0;

  @override
  bool get subscribed => _subscribed;

  @override
  Future<void> subscribe() async {
    subscribeCalls++;
    _subscribed = true;
  }

  @override
  Future<void> unsubscribe() async {
    unsubscribeCalls++;
    _subscribed = false;
  }
}

/// A session where [streamingUsers] have a screen share published, which we
/// may or may not be receiving. No LiveKit room: the publication is simulated.
class _StreamingSession extends VoiceSession {
  _StreamingSession({Set<String>? streamingUsers})
    : streamingUsers = streamingUsers ?? {'u2'};

  final Set<String> streamingUsers;
  final watched = <String>{};
  final calls = <(String, bool)>[];

  @override
  bool remoteIsStreaming(String userId) => streamingUsers.contains(userId);

  @override
  bool isWatchingStream(String userId) => watched.contains(userId);

  @override
  Future<void> setWatchingStream(String userId, bool watch) async {
    calls.add((userId, watch));
    if (watch) {
      watched.add(userId);
    } else {
      watched.remove(userId);
    }
    onTracksChanged?.call();
  }
}

class _ConnectedVoiceController extends VoiceController {
  _ConnectedVoiceController(this._session);

  final _StreamingSession _session;

  @override
  VoiceConnection build() {
    debugSession = _session;
    _session.onTracksChanged = () =>
        state = state.copyWith(tick: state.tick + 1);
    return const VoiceConnection(channelId: 'c1', spaceId: 's1');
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

class _FakeSettingsController extends SettingsController {
  @override
  AccordSettings build() => const AccordSettings();
}

Widget _host(
  _ConnectedVoiceController voice, {
  Map<String, AccordVoiceState>? states,
}) => ProviderScope(
  overrides: [
    accordAuthProvider.overrideWithValue(const AccordAuthLoggedOut()),
    settingsControllerProvider.overrideWith(_FakeSettingsController.new),
    voiceControllerProvider.overrideWith(() => voice),
    voiceStatesControllerProvider('').overrideWith(
      () => _FakeVoiceStates(
        states ??
            {
              'u1': AccordVoiceState(userId: 'u1', channelId: 'c1'),
              'u2': AccordVoiceState(
                userId: 'u2',
                channelId: 'c1',
                selfStream: true,
              ),
            },
      ),
    ),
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
);

void main() {
  group('selective subscription policy', () {
    test('voiceConnectOptions disables autoSubscribe on native and web', () {
      expect(voiceConnectOptions(false).autoSubscribe, isFalse);
      expect(voiceConnectOptions(true).autoSubscribe, isFalse);
    });

    test('isScreenShareSource matches only screen-share video and audio', () {
      expect(isScreenShareSource(TrackSource.screenShareVideo), isTrue);
      expect(isScreenShareSource(TrackSource.screenShareAudio), isTrue);
      expect(isScreenShareSource(TrackSource.microphone), isFalse);
      expect(isScreenShareSource(TrackSource.camera), isFalse);
      expect(isScreenShareSource(TrackSource.unknown), isFalse);
    });

    test('shouldSubscribeToTrack gates only screen shares behind watch', () {
      expect(
        shouldSubscribeToTrack(
          source: TrackSource.microphone,
          watchingStream: false,
        ),
        isTrue,
      );
      expect(
        shouldSubscribeToTrack(
          source: TrackSource.camera,
          watchingStream: false,
        ),
        isTrue,
      );
      expect(
        shouldSubscribeToTrack(
          source: TrackSource.screenShareVideo,
          watchingStream: false,
        ),
        isFalse,
      );
      expect(
        shouldSubscribeToTrack(
          source: TrackSource.screenShareAudio,
          watchingStream: false,
        ),
        isFalse,
      );
      expect(
        shouldSubscribeToTrack(
          source: TrackSource.screenShareVideo,
          watchingStream: true,
        ),
        isTrue,
      );
      expect(
        shouldSubscribeToTrack(
          source: TrackSource.screenShareAudio,
          watchingStream: true,
        ),
        isTrue,
      );
    });
  });

  group('VoiceSession stream watch & subscription toggling', () {
    test('initial sync subscribes mic/camera but not screen shares', () async {
      final session = VoiceSession();
      final mic = _FakePublication(TrackSource.microphone);
      final cam = _FakePublication(TrackSource.camera);
      final screenVideo = _FakePublication(TrackSource.screenShareVideo);
      final screenAudio = _FakePublication(TrackSource.screenShareAudio);

      await session.syncRemotePublications('u2', [
        mic,
        cam,
        screenVideo,
        screenAudio,
      ]);

      expect(mic.subscribed, isTrue);
      expect(cam.subscribed, isTrue);
      expect(screenVideo.subscribed, isFalse);
      expect(screenAudio.subscribed, isFalse);
      expect(screenVideo.subscribeCalls, 0);
      expect(screenAudio.subscribeCalls, 0);
    });

    test('watch and stop toggle screen-share video and audio only', () async {
      final session = VoiceSession();
      var trackTicks = 0;
      session.onTracksChanged = () => trackTicks++;

      final mic = _FakePublication(TrackSource.microphone, subscribed: true);
      final screenVideo = _FakePublication(TrackSource.screenShareVideo);
      final screenAudio = _FakePublication(TrackSource.screenShareAudio);
      final pubs = [mic, screenVideo, screenAudio];

      await session.setWatchingStream('u2', true);
      await session.syncScreenSharePublications('u2', pubs);

      expect(session.isWatchingStream('u2'), isTrue);
      expect(screenVideo.subscribed, isTrue);
      expect(screenAudio.subscribed, isTrue);
      expect(screenVideo.subscribeCalls, 1);
      expect(screenAudio.subscribeCalls, 1);
      expect(mic.subscribeCalls, 0);
      expect(mic.unsubscribeCalls, 0);
      expect(trackTicks, 1);

      await session.setWatchingStream('u2', false);
      await session.syncScreenSharePublications('u2', pubs);

      expect(session.isWatchingStream('u2'), isFalse);
      expect(screenVideo.subscribed, isFalse);
      expect(screenAudio.subscribed, isFalse);
      expect(screenVideo.unsubscribeCalls, 1);
      expect(screenAudio.unsubscribeCalls, 1);
      expect(mic.subscribed, isTrue);
      expect(mic.unsubscribeCalls, 0);
      expect(trackTicks, 2);
    });

    test(
      'publish and unpublish announce stream events and reset watch state',
      () async {
        final session = VoiceSession();
        final streamEvents = <(String, bool)>[];
        session.onRemoteStreamChanged = (userId, {required started}) =>
            streamEvents.add((userId, started));

        final screenVideo = _FakePublication(TrackSource.screenShareVideo);
        final screenAudio = _FakePublication(TrackSource.screenShareAudio);

        await session.handleTrackPublished('u2', screenVideo);
        await session.handleTrackPublished('u2', screenAudio);

        expect(screenVideo.subscribed, isFalse);
        expect(screenAudio.subscribed, isFalse);
        expect(streamEvents, [('u2', true)]);

        // Opt in to watching, then peer ends their stream.
        await session.setWatchingStream('u2', true);
        expect(session.isWatchingStream('u2'), isTrue);

        // Late-arriving screen audio while already watching subscribes cleanly.
        final lateAudio = _FakePublication(TrackSource.screenShareAudio);
        await session.handleTrackPublished('u2', lateAudio);
        expect(lateAudio.subscribed, isTrue);
        expect(streamEvents, [('u2', true)]);

        session.handleTrackUnpublished('u2', TrackSource.screenShareVideo);
        expect(session.isWatchingStream('u2'), isFalse);
        expect(streamEvents, [('u2', true), ('u2', false)]);
      },
    );

    test(
      'reconcilePublicationSubscription drops already-subscribed unwatched '
      'streams and disconnect clears watch state',
      () async {
        final session = VoiceSession();
        final stale = _FakePublication(
          TrackSource.screenShareVideo,
          subscribed: true,
        );

        await session.reconcilePublicationSubscription(
          stale,
          watchingStream: false,
        );
        expect(stale.subscribed, isFalse);
        expect(stale.unsubscribeCalls, 1);

        await session.setWatchingStream('u2', true);
        expect(session.isWatchingStream('u2'), isTrue);
        await session.disconnect();
        expect(session.isWatchingStream('u2'), isFalse);
      },
    );
  });

  group('VoiceChannelView stream watch UI', () {
    testWidgets("a peer's stream is a live card until you choose to watch it", (
      tester,
    ) async {
      final session = _StreamingSession();
      final voice = _ConnectedVoiceController(session);
      await tester.pumpWidget(_host(voice));
      await tester.pump();

      // Nothing is received by default: the tile only says they are live.
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.byKey(const Key('watch-stream-u2')), findsOneWidget);
      expect(find.byKey(const Key('stop-watching-u2')), findsNothing);
      expect(session.calls, isEmpty);

      await tester.tap(find.byKey(const Key('watch-stream-u2')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(session.calls, [('u2', true)]);
      expect(find.text('LIVE'), findsNothing);
      expect(find.byKey(const Key('stop-watching-u2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('stop-watching-u2')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(session.calls, [('u2', true), ('u2', false)]);
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.byKey(const Key('watch-stream-u2')), findsOneWidget);
      expect(find.byKey(const Key('stop-watching-u2')), findsNothing);
    });

    testWidgets(
      'unwatched peer stream in the spotlight strip stays compact and tappable',
      (tester) async {
        final session = _StreamingSession(streamingUsers: {'u2', 'u3'});
        final voice = _ConnectedVoiceController(session);
        await tester.pumpWidget(
          _host(
            voice,
            states: {
              'u1': AccordVoiceState(userId: 'u1', channelId: 'c1'),
              'u2': AccordVoiceState(
                userId: 'u2',
                channelId: 'c1',
                selfStream: true,
              ),
              'u3': AccordVoiceState(
                userId: 'u3',
                channelId: 'c1',
                selfStream: true,
              ),
            },
          ),
        );
        await tester.pump();

        expect(find.text('LIVE'), findsNWidgets(2));

        // Watch u2: u2 fills the spotlight while u3's LIVE card moves into the
        // compact strip below without overflowing.
        await tester.tap(find.byKey(const Key('watch-stream-u2')));
        await tester.pump(const Duration(milliseconds: 400));

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('stop-watching-u2')), findsOneWidget);
        expect(find.byKey(const Key('watch-stream-u3')), findsOneWidget);
        expect(find.text('LIVE'), findsOneWidget);
      },
    );

    testWidgets('mobile portrait layout renders LIVE card and Watch/Stop '
        'without overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final session = _StreamingSession();
      final voice = _ConnectedVoiceController(session);
      await tester.pumpWidget(_host(voice));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.byKey(const Key('watch-stream-u2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('watch-stream-u2')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('stop-watching-u2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('stop-watching-u2')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('watch-stream-u2')), findsOneWidget);
    });
  });
}
