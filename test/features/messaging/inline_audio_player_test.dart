import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:bonfire/features/messaging/views/inline_audio_player.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAudioBackend implements InlineAudioBackend {
  _FakeAudioBackend({this.failPlay = false});

  final bool failPlay;
  final positionController = StreamController<Duration>.broadcast();
  final durationController = StreamController<Duration>.broadcast();
  final stateController = StreamController<PlayerState>.broadcast();
  final completeController = StreamController<void>.broadcast();
  final List<String> log = [];
  Source? lastSource;

  @override
  Stream<Duration> get onPositionChanged => positionController.stream;

  @override
  Stream<Duration> get onDurationChanged => durationController.stream;

  @override
  Stream<PlayerState> get onPlayerStateChanged => stateController.stream;

  @override
  Stream<void> get onPlayerComplete => completeController.stream;

  @override
  Future<void> play(Source source) async {
    log.add('play');
    lastSource = source;
    if (failPlay) throw StateError('no audio backend');
    stateController.add(PlayerState.playing);
  }

  @override
  Future<void> pause() async {
    log.add('pause');
    stateController.add(PlayerState.paused);
  }

  @override
  Future<void> resume() async {
    log.add('resume');
    stateController.add(PlayerState.playing);
  }

  @override
  Future<void> seek(Duration position) async {
    log.add('seek:${position.inMilliseconds}');
    positionController.add(position);
  }

  @override
  Future<void> stop() async {
    log.add('stop');
    stateController.add(PlayerState.stopped);
  }

  @override
  Future<void> dispose() async {
    log.add('dispose');
    await positionController.close();
    await durationController.close();
    await stateController.close();
    await completeController.close();
  }
}

Widget _wrap(Widget child) => MaterialApp(
  theme: buildAppTheme(AppThemePreset.dark),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('labels voice message attachments with a mic icon', (
    tester,
  ) async {
    var created = 0;
    await tester.pumpWidget(
      _wrap(
        InlineAudioPlayer(
          url: 'https://cdn.example/voice-message-20261022-090507.m4a',
          filename: 'voice-message-20261022-090507.m4a',
          backendFactory: () {
            created++;
            return _FakeAudioBackend();
          },
        ),
      ),
    );

    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byIcon(Icons.audiotrack), findsNothing);
    expect(find.text('Voice message'), findsOneWidget);
    expect(find.text('voice-message-20261022-090507.m4a'), findsNothing);
    expect(find.text('00:00 / 00:00'), findsOneWidget);
    // Player is created lazily on first play, not at build time.
    expect(created, 0);
  });

  testWidgets('labels ordinary audio files with audiotrack and filename', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        InlineAudioPlayer(
          url: 'https://cdn.example/song.mp3',
          filename: 'song.mp3',
          backendFactory: _FakeAudioBackend.new,
        ),
      ),
    );

    expect(find.byIcon(Icons.audiotrack), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsNothing);
    expect(find.text('song.mp3'), findsOneWidget);
    expect(find.text('Voice message'), findsNothing);
  });

  testWidgets('plays, pauses, completes, replays, and disposes cleanly', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    await tester.pumpWidget(
      _wrap(
        InlineAudioPlayer(
          url: 'https://cdn.example/voice-message-20261022-090507.webm',
          filename: 'voice-message-20261022-090507.webm',
          backendFactory: () => backend,
        ),
      ),
    );

    // First tap: creates player and starts playback.
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(backend.log, ['play']);
    expect(backend.lastSource, isA<UrlSource>());
    expect(find.byTooltip('Pause'), findsOneWidget);

    // Duration & position updates render in the transport readout.
    backend.durationController.add(const Duration(seconds: 12));
    backend.positionController.add(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('00:05 / 00:12'), findsOneWidget);

    // Pause then resume.
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(backend.log, ['play', 'pause']);
    expect(find.byTooltip('Play'), findsOneWidget);

    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(backend.log, ['play', 'pause', 'resume']);

    // Completing resets position and re-arms play from scratch.
    backend.completeController.add(null);
    await tester.pump();
    expect(find.text('00:00 / 00:12'), findsOneWidget);
    expect(find.byTooltip('Play'), findsOneWidget);

    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(backend.log, ['play', 'pause', 'resume', 'play']);

    // Unmounting stops before disposing so audio sessions release cleanly.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final stopIndex = backend.log.lastIndexOf('stop');
    final disposeIndex = backend.log.lastIndexOf('dispose');
    expect(stopIndex, isNonNegative);
    expect(disposeIndex, greaterThan(stopIndex));
  });

  testWidgets('surfaces inline error when playback fails', (tester) async {
    final backend = _FakeAudioBackend(failPlay: true);
    await tester.pumpWidget(
      _wrap(
        InlineAudioPlayer(
          url: 'https://cdn.example/voice-message-20261022-090507.m4a',
          filename: 'voice-message-20261022-090507.m4a',
          backendFactory: () => backend,
        ),
      ),
    );

    await tester.tap(find.byTooltip('Play'));
    await tester.pump();

    expect(find.text('Could not play audio'), findsOneWidget);
    expect(find.byTooltip('Play'), findsOneWidget);
  });

  testWidgets('guards iOS inline playback during an active LiveKit call', (
    tester,
  ) async {
    var created = 0;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    soundManager.voiceSessionActive = true;
    try {
      await tester.pumpWidget(
        _wrap(
          InlineAudioPlayer(
            url: 'https://cdn.example/voice-message-20261022-090507.m4a',
            filename: 'voice-message-20261022-090507.m4a',
            backendFactory: () {
              created++;
              return _FakeAudioBackend();
            },
          ),
        ),
      );

      await tester.tap(find.byTooltip('Play'));
      await tester.pump();

      expect(created, 0);
      expect(find.text('Leave the voice call to play audio'), findsOneWidget);
    } finally {
      soundManager.voiceSessionActive = false;
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
