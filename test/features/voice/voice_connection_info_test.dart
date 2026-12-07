import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/voice_stats.dart';
import 'package:bonfire/features/voice/views/voice_bar.dart';
import 'package:bonfire/features/voice/views/voice_connection_info.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeUsers extends AccordUsersController {
  _FakeUsers(this._users);
  final Map<String, AccordUser> _users;

  @override
  Map<String, AccordUser> build(String serverKey) => _users;

  @override
  void ensure(String userId) {}
}

class _FakeSession extends VoiceSession {
  _FakeSession(this._snapshots);
  final List<VoiceLinkSnapshot> _snapshots;
  int calls = 0;

  @override
  Future<VoiceLinkSnapshot> collectStats() async {
    final index = calls < _snapshots.length ? calls : _snapshots.length - 1;
    calls++;
    return _snapshots[index];
  }
}

class _FakeVoiceController extends VoiceController {
  _FakeVoiceController(this._state, this._fakeSession);
  final VoiceConnection _state;
  final VoiceSession? _fakeSession;

  @override
  VoiceConnection build() {
    debugSession = _fakeSession;
    return _state;
  }
}

Widget _host({
  required Widget child,
  required VoiceConnection state,
  VoiceSession? session,
  Map<String, AccordUser> users = const {},
}) {
  final serverKey = state.serverKey ?? '';
  return ProviderScope(
    overrides: [
      voiceControllerProvider.overrideWith(
        () => _FakeVoiceController(state, session),
      ),
      accordUsersControllerProvider(serverKey).overrideWith(
        () => _FakeUsers(users),
      ),
    ],
    child: MaterialApp(
      theme: buildAppTheme(AppThemePreset.dark),
      home: Scaffold(body: child),
    ),
  );
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets(
    'voice bar connection info button opens dialog and polls stats every 2 s',
    (tester) async {
      _setViewport(tester, const Size(1280, 800));
      final session = _FakeSession([
        const VoiceLinkSnapshot(
          quality: 'excellent',
          outgoing: VoiceStreamSample(
            timestampMs: 1000,
            bytes: 10000,
            packets: 95,
            packetsLost: 5,
            jitterSeconds: 0.012,
            roundTripSeconds: 0.045,
            codec: 'audio/opus',
            channels: 1,
            clockRate: 48000,
          ),
          incoming: {
            'u-alice': VoiceStreamSample(
              timestampMs: 1000,
              bytes: 20000,
              packets: 100,
              packetsLost: 0,
              jitterSeconds: 0.008,
              concealedSamples: 4800,
              totalSamplesDuration: 10,
              codec: 'audio/opus',
              channels: 2,
              clockRate: 48000,
            ),
          },
        ),
        const VoiceLinkSnapshot(
          quality: 'excellent',
          outgoing: VoiceStreamSample(
            timestampMs: 3000,
            bytes: 34000,
            packets: 195,
            packetsLost: 5,
            jitterSeconds: 0.010,
            roundTripSeconds: 0.040,
            codec: 'audio/opus',
            channels: 1,
            clockRate: 48000,
          ),
          incoming: {
            'u-alice': VoiceStreamSample(
              timestampMs: 3000,
              bytes: 36000,
              packets: 200,
              packetsLost: 0,
              jitterSeconds: 0.008,
              concealedSamples: 4800,
              totalSamplesDuration: 10,
              codec: 'audio/opus',
              channels: 2,
              clockRate: 48000,
            ),
          },
        ),
      ]);

      await tester.pumpWidget(
        _host(
          child: const VoiceBar(),
          state: const VoiceConnection(
            channelId: 'c1',
            serverKey: 'srv-1',
            selfMute: true,
            sessionState: VoiceSessionState.connected,
          ),
          session: session,
          users: {
            'u-alice': AccordUser(
              id: 'u-alice',
              username: 'alice',
              displayName: 'Alice',
            ),
          },
        ),
      );

      final button = find.byKey(const Key('voice-bar-connection-info'));
      expect(button, findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Voice connection'), findsOneWidget);
      expect(find.text('Excellent'), findsOneWidget);
      expect(find.text('Your microphone'), findsOneWidget);
      expect(find.text('Opus 48 kHz mono'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Opus 48 kHz stereo'), findsOneWidget);
      expect(find.text('45 ms'), findsOneWidget);
      expect(find.text('1.0 %'), findsOneWidget);
      // Initial sample has no previous delta, so both streams report 0 kbps.
      expect(find.text('0 kbps'), findsNWidgets(2));

      // Advance 2 seconds: outgoing 24 000 B / 2 s = 96 kbps,
      // incoming 16 000 B / 2 s = 64 kbps.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(session.calls, greaterThanOrEqualTo(2));
      expect(find.text('96 kbps'), findsOneWidget);
      expect(find.text('64 kbps'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'panel renders muted mic, empty receivers, and missing fields gracefully',
    (tester) async {
      final session = _FakeSession([
        const VoiceLinkSnapshot(quality: 'poor'),
      ]);

      await tester.pumpWidget(
        _host(
          child: const VoiceConnectionInfoPanel(asSheet: false),
          state: const VoiceConnection(
            channelId: 'c1',
            serverKey: 'srv-1',
            selfMute: true,
            sessionState: VoiceSessionState.connected,
          ),
          session: session,
        ),
      );
      await tester.pump();

      expect(find.text('Poor'), findsOneWidget);
      expect(find.text('Muted or not published'), findsOneWidget);
      expect(find.text('Nobody else is sending audio'), findsOneWidget);
    },
  );

  testWidgets(
    'panel renders em-dashes for null counters and fits narrow mobile sheet',
    (tester) async {
      _setViewport(tester, const Size(360, 700));
      final session = _FakeSession([
        const VoiceLinkSnapshot(
          quality: 'unknown',
          outgoing: VoiceStreamSample(
            timestampMs: 1000,
            bytes: 0,
            packets: 0,
          ),
        ),
      ]);

      await tester.pumpWidget(
        _host(
          child: const VoiceConnectionInfoPanel(asSheet: true),
          state: const VoiceConnection(
            channelId: 'c1',
            serverKey: 'srv-1',
            selfMute: true,
            sessionState: VoiceSessionState.connected,
          ),
          session: session,
        ),
      );
      await tester.pump();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Voice connection'), findsOneWidget);
      expect(find.text('Measuring'), findsOneWidget);
      expect(find.text('Sending to the server'), findsOneWidget);
      // Loss, Jitter, and Round trip are all null → rendered as em-dash.
      expect(find.text('—'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
  );
}
