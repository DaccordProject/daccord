import 'dart:async';
import 'dart:typed_data';

import 'package:bonfire/features/messaging/utils/attachment_types.dart';
import 'package:bonfire/features/messaging/utils/voice_message.dart';
import 'package:bonfire/features/messaging/views/voice_message_recorder.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show micPermissionDeniedMessage;
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

class _FakeRecorderBackend implements VoiceRecorderBackend {
  _FakeRecorderBackend({
    this.permission = true,
    this.supportedEncoders = const {AudioEncoder.aacLc},
    this.stopResult = '/tmp/recording.m4a',
    Uint8List? recordedBytes,
  }) : recordedBytes =
           recordedBytes ??
           Uint8List.fromList([0, 0, 0, 0x18, ...'ftypM4A '.codeUnits, 1, 2]);

  final bool permission;
  final Set<AudioEncoder> supportedEncoders;
  final String? stopResult;
  final Uint8List recordedBytes;

  Completer<bool>? permissionGate;
  Completer<void>? startGate;
  Completer<String?>? stopGate;

  final amplitudeController = StreamController<double>.broadcast();
  final List<String> log = [];
  final List<String?> discardedPaths = [];
  RecordConfig? lastConfig;
  String? lastStartPath;

  @override
  Future<bool> hasPermission() async {
    log.add('hasPermission');
    if (permissionGate != null) return permissionGate!.future;
    return permission;
  }

  @override
  Future<bool> isEncoderSupported(AudioEncoder encoder) async {
    log.add('isEncoderSupported:${encoder.name}');
    return supportedEncoders.contains(encoder);
  }

  @override
  Future<String> preparePath(String filename) async {
    log.add('preparePath:$filename');
    return '/tmp/$filename';
  }

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    log.add('start');
    lastConfig = config;
    lastStartPath = path;
    if (startGate != null) await startGate!.future;
  }

  @override
  Stream<double> onAmplitudeDbChanged(Duration interval) =>
      amplitudeController.stream;

  @override
  Future<String?> stop() async {
    log.add('stop');
    if (stopGate != null) return stopGate!.future;
    return stopResult;
  }

  @override
  Future<void> cancel() async {
    log.add('cancel');
  }

  @override
  Future<Uint8List> readAndDelete(String result) async {
    log.add('readAndDelete:$result');
    return recordedBytes;
  }

  @override
  Future<void> discard(String? result) async {
    log.add('discard:$result');
    discardedPaths.add(result);
  }

  @override
  Future<void> dispose() async {
    log.add('dispose');
    if (!amplitudeController.isClosed) {
      await amplitudeController.close();
    }
  }
}

Widget _wrap(Widget child) => MaterialApp(
  theme: buildAppTheme(AppThemePreset.dark),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('transitions from Starting to recording with live timer and meter', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend()..startGate = Completer<void>();
    var now = DateTime(2026, 10, 22, 9, 5, 7);

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) {},
          onClosed: (_) {},
          backendFactory: () => backend,
          clock: () => now,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    // Still waiting for start(): shows Starting and Send is disabled.
    expect(find.text('Starting…'), findsOneWidget);
    final sendBefore = tester.widget<IconButton>(
      find.byKey(const Key('voice-message-send')),
    );
    expect(sendBefore.onPressed, isNull);

    backend.startGate!.complete();
    await tester.pump();
    await tester.pump();

    expect(find.text('0:00'), findsOneWidget);
    final sendAfter = tester.widget<IconButton>(
      find.byKey(const Key('voice-message-send')),
    );
    expect(sendAfter.onPressed, isNotNull);

    // Advance clock and ticker -> timer updates.
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('0:03'), findsOneWidget);

    // Amplitude updates meter and survives NaN.
    backend.amplitudeController.add(-30);
    await tester.pump();
    await tester.pump();
    var meter = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(meter.value, closeTo(0.5, 0.001));

    backend.amplitudeController.add(double.nan);
    await tester.pump();
    await tester.pump();
    meter = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(meter.value, 0.0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('permission denied closes with actionable message', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend(permission: false);
    String? closedError;
    var closedCalls = 0;

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) => fail('should not record without permission'),
          onClosed: (error) {
            closedCalls++;
            closedError = error;
          },
          backendFactory: () => backend,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    expect(closedCalls, 1);
    expect(closedError, micPermissionDeniedMessage);
    expect(backend.log, isNot(contains('start')));
  });

  testWidgets('no supported encoder closes with explanation', (tester) async {
    final backend = _FakeRecorderBackend(supportedEncoders: const {});
    String? closedError;

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) => fail('should not record'),
          onClosed: (error) => closedError = error,
          backendFactory: () => backend,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    expect(closedError, 'This device cannot record audio');
    expect(backend.log, isNot(contains('start')));
  });

  testWidgets('falls back to Opus and picks webm on web with audio/webm MIME', (
    tester,
  ) async {
    final webmBytes = Uint8List.fromList([
      0x1A,
      0x45,
      0xDF,
      0xA3,
      ...List.filled(20, 0),
      ...'webm'.codeUnits,
      ...List.filled(20, 0),
    ]);
    final backend = _FakeRecorderBackend(
      supportedEncoders: const {AudioEncoder.opus},
      stopResult: 'blob:https://accord.example/abc',
      recordedBytes: webmBytes,
    );
    var now = DateTime(2026, 10, 22, 9, 5, 7);
    PendingAttachment? recorded;

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (file) => recorded = file,
          onClosed: (error) => fail('unexpected close: $error'),
          backendFactory: () => backend,
          clock: () => now,
          isWebOverride: true,
        ),
      ),
    );
    await tester.pump();

    expect(backend.lastConfig?.encoder, AudioEncoder.opus);
    now = now.add(const Duration(seconds: 2));
    await tester.tap(find.byKey(const Key('voice-message-send')));
    await tester.pump();

    expect(recorded, isNotNull);
    expect(recorded!.name, 'voice-message-20261022-090507.webm');
    expect(recorded!.contentType, 'audio/webm');
    expect(recorded!.preview, AttachmentPreview.audio);
    expect(recorded!.bytes, webmBytes);
  });

  testWidgets('recordings shorter than a second are discarded', (tester) async {
    final backend = _FakeRecorderBackend(stopResult: '/tmp/short.m4a');
    var now = DateTime(2026, 10, 22, 9, 5, 7);
    String? closedError;

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) => fail('short clip must not be sent'),
          onClosed: (error) => closedError = error,
          backendFactory: () => backend,
          clock: () => now,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    now = now.add(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('voice-message-send')));
    await tester.pump();

    expect(closedError, contains('at least a second'));
    expect(backend.discardedPaths, contains('/tmp/short.m4a'));
  });

  testWidgets('auto-stops and sends at maxVoiceMessageDuration', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend(stopResult: '/tmp/max.m4a');
    var now = DateTime(2026, 10, 22, 9, 5, 7);
    PendingAttachment? recorded;

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (file) => recorded = file,
          onClosed: (error) => fail('unexpected close: $error'),
          backendFactory: () => backend,
          clock: () => now,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    now = now.add(maxVoiceMessageDuration);
    await tester.pump(const Duration(milliseconds: 250));

    expect(recorded, isNotNull);
    expect(recorded!.name, 'voice-message-20261022-090507.m4a');
    expect(recorded!.contentType, 'audio/mp4');
  });

  testWidgets('discard cancels active recording and closes without error', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend();
    var closed = false;
    String? closedError = 'sentinel';

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) => fail('discarded clip must not be sent'),
          onClosed: (error) {
            closed = true;
            closedError = error;
          },
          backendFactory: () => backend,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('voice-message-discard')));
    await tester.pump();

    expect(closed, isTrue);
    expect(closedError, isNull);
    expect(backend.log, contains('cancel'));
    expect(backend.log, isNot(contains('stop')));
  });

  testWidgets('double-tapping send invokes stop and onRecorded once', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend()..stopGate = Completer<String?>();
    var now = DateTime(2026, 10, 22, 9, 5, 7);
    var recordedCount = 0;

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) => recordedCount++,
          onClosed: (error) => fail('unexpected close: $error'),
          backendFactory: () => backend,
          clock: () => now,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    now = now.add(const Duration(seconds: 2));
    await tester.tap(find.byKey(const Key('voice-message-send')));
    await tester.pump();
    // Second tap while stop is in flight is disabled/ignored.
    await tester.tap(
      find.byKey(const Key('voice-message-send')),
      warnIfMissed: false,
    );
    await tester.pump();

    backend.stopGate!.complete('/tmp/once.m4a');
    await tester.pump();

    expect(backend.log.where((e) => e == 'stop'), hasLength(1));
    expect(recordedCount, 1);
  });

  testWidgets('disposing while recording cancels before disposing backend', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend();

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) {},
          onClosed: (_) {},
          backendFactory: () => backend,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final cancelIndex = backend.log.indexOf('cancel');
    final disposeIndex = backend.log.indexOf('dispose');
    expect(cancelIndex, isNonNegative);
    expect(disposeIndex, greaterThan(cancelIndex));
  });

  testWidgets('disposing while permission is pending never starts recording', (
    tester,
  ) async {
    final backend = _FakeRecorderBackend()..permissionGate = Completer<bool>();

    await tester.pumpWidget(
      _wrap(
        VoiceMessageRecorder(
          onRecorded: (_) => fail('disposed'),
          onClosed: (_) => fail('disposed'),
          backendFactory: () => backend,
          isWebOverride: false,
        ),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    backend.permissionGate!.complete(true);
    await tester.pump();

    expect(backend.log, isNot(contains('start')));
    expect(backend.log.where((e) => e == 'dispose'), hasLength(1));
  });

  testWidgets(
    'disposing while start is in flight cancels, discards path, then disposes',
    (tester) async {
      final backend = _FakeRecorderBackend()..startGate = Completer<void>();

      await tester.pumpWidget(
        _wrap(
          VoiceMessageRecorder(
            onRecorded: (_) => fail('disposed'),
            onClosed: (_) => fail('disposed'),
            backendFactory: () => backend,
            isWebOverride: false,
          ),
        ),
      );
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      // Backend must wait for in-flight start() before disposing.
      expect(backend.log, isNot(contains('dispose')));

      backend.startGate!.complete();
      await tester.pump();

      final cancelIndex = backend.log.indexOf('cancel');
      final disposeIndex = backend.log.indexOf('dispose');
      expect(cancelIndex, isNonNegative);
      expect(backend.discardedPaths, contains(backend.lastStartPath));
      expect(disposeIndex, greaterThan(cancelIndex));
      expect(backend.log.where((e) => e == 'dispose'), hasLength(1));
    },
  );
}
