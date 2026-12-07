import 'dart:async';

import 'package:bonfire/features/messaging/utils/attachment_types.dart';
import 'package:bonfire/features/messaging/utils/voice_message.dart';
import 'package:bonfire/features/messaging/utils/voice_recording_storage.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show micPermissionDeniedMessage;
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:record/record.dart';

/// Thin seam over `record`'s [AudioRecorder] and platform recording storage so
/// [VoiceMessageRecorder] can be widget-tested deterministically across every
/// state transition without native plugins or filesystem side effects.
@visibleForTesting
abstract interface class VoiceRecorderBackend {
  Future<bool> hasPermission();
  Future<bool> isEncoderSupported(AudioEncoder encoder);
  Future<String> preparePath(String filename);
  Future<void> start(RecordConfig config, {required String path});
  Stream<double> onAmplitudeDbChanged(Duration interval);
  Future<String?> stop();
  Future<void> cancel();
  Future<Uint8List> readAndDelete(String result);
  Future<void> discard(String? result);
  Future<void> dispose();
}

class _RecordBackend implements VoiceRecorderBackend {
  final AudioRecorder _recorder = AudioRecorder();

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<bool> isEncoderSupported(AudioEncoder encoder) =>
      _recorder.isEncoderSupported(encoder);

  @override
  Future<String> preparePath(String filename) =>
      prepareVoiceRecordingPath(filename);

  @override
  Future<void> start(RecordConfig config, {required String path}) =>
      _recorder.start(config, path: path);

  @override
  Stream<double> onAmplitudeDbChanged(Duration interval) =>
      _recorder.onAmplitudeChanged(interval).map((a) => a.current);

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<Uint8List> readAndDelete(String result) =>
      readAndDeleteVoiceRecording(result);

  @override
  Future<void> discard(String? result) => discardVoiceRecording(result);

  @override
  Future<void> dispose() => _recorder.dispose();
}

/// Records a voice message in place of the composer's text field: a red dot,
/// the elapsed time, a live level bar, discard and send. Recording starts as
/// soon as the widget appears and stops (sending) at [maxVoiceMessageDuration].
///
/// [onRecorded] receives the finished recording as an attachment;
/// [onClosed] runs when the recorder goes away without one, with the reason
/// when that was a failure rather than the user discarding it.
class VoiceMessageRecorder extends StatefulWidget {
  const VoiceMessageRecorder({
    super.key,
    required this.onRecorded,
    required this.onClosed,
    @visibleForTesting this.backendFactory,
    @visibleForTesting this.clock = DateTime.now,
    @visibleForTesting this.isWebOverride,
  });

  final ValueChanged<PendingAttachment> onRecorded;
  final void Function(String? error) onClosed;

  @visibleForTesting
  final VoiceRecorderBackend Function()? backendFactory;

  @visibleForTesting
  final DateTime Function() clock;

  @visibleForTesting
  final bool? isWebOverride;

  @override
  State<VoiceMessageRecorder> createState() => _VoiceMessageRecorderState();
}

class _VoiceMessageRecorderState extends State<VoiceMessageRecorder> {
  late final VoiceRecorderBackend _backend =
      widget.backendFactory?.call() ?? _RecordBackend();
  StreamSubscription<double>? _amplitude;
  Timer? _ticker;
  DateTime? _startedAt;
  AudioEncoder? _encoder;
  Duration _elapsed = Duration.zero;
  double _level = 0;

  bool _startInFlight = false;
  bool _nativeStarted = false;
  bool _stopping = false;
  bool _discarding = false;
  bool _finished = false;
  bool _disposed = false;
  bool _backendDisposed = false;

  bool get _isWeb => widget.isWebOverride ?? kIsWeb;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    _startInFlight = true;
    String? startedPath;
    try {
      if (!await _backend.hasPermission()) {
        _close(micPermissionDeniedMessage);
        return;
      }
      if (_finished || _disposed || !mounted) return;
      AudioEncoder? encoder;
      for (final candidate in voiceMessageEncoders) {
        if (await _backend.isEncoderSupported(candidate)) {
          encoder = candidate;
          break;
        }
        if (_finished || _disposed || !mounted) return;
      }
      if (_finished || _disposed || !mounted) return;
      if (encoder == null) {
        _close('This device cannot record audio');
        return;
      }
      final startedAt = widget.clock();
      final filename = voiceMessageFilename(
        startedAt,
        voiceMessageExtension(encoder, web: _isWeb),
      );
      final path = await _backend.preparePath(filename);
      if (_finished || _disposed || !mounted) return;
      await _backend.start(
        RecordConfig(
          encoder: encoder,
          numChannels: 1,
          bitRate: 64000,
          autoGain: true,
          echoCancel: true,
          noiseSuppress: true,
        ),
        path: path,
      );
      startedPath = path;
      _nativeStarted = true;
      if (_finished || _disposed || !mounted) {
        // Discarded or disposed while `start()` was in flight: cancel before
        // releasing so native capture and temporary storage never leak.
        _nativeStarted = false;
        if (_disposed) {
          await _releaseBackend(cancel: true, discardPath: startedPath);
        } else {
          try {
            await _backend.cancel();
          } catch (_) {}
          await _backend.discard(startedPath);
        }
        return;
      }
      _encoder = encoder;
      _startedAt = startedAt;
      _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        final raw = widget.clock().difference(startedAt);
        final elapsed = raw.isNegative ? Duration.zero : raw;
        if (elapsed >= maxVoiceMessageDuration) {
          unawaited(_send());
          return;
        }
        if (mounted && !_finished && !_stopping) {
          setState(() => _elapsed = elapsed);
        }
      });
      _amplitude = _backend
          .onAmplitudeDbChanged(const Duration(milliseconds: 100))
          .listen(
            (db) {
              final level = normalizeRecordingLevel(db);
              if (mounted && !_finished && !_stopping) {
                setState(() => _level = level);
              }
            },
            onError: (_) {
              // Non-fatal: keep recording even if amplitude polling fails.
            },
          );
      setState(() {});
    } catch (e) {
      _close('Could not start recording: $e');
    } finally {
      _startInFlight = false;
      if (_disposed) {
        final shouldCancel = _nativeStarted;
        _nativeStarted = false;
        unawaited(
          _releaseBackend(
            cancel: shouldCancel,
            discardPath: shouldCancel ? startedPath : null,
          ),
        );
      }
    }
  }

  Future<void> _send() async {
    if (_finished || _stopping || _encoder == null || _startedAt == null) {
      return;
    }
    _stopTimers();
    final encoder = _encoder!;
    final startedAt = _startedAt!;
    final rawElapsed = widget.clock().difference(startedAt);
    final elapsed = rawElapsed.isNegative ? Duration.zero : rawElapsed;
    _stopping = true;
    _nativeStarted = false;
    if (mounted) setState(() {});
    try {
      final result = await _backend.stop();
      if (_disposed || !mounted) {
        await _backend.discard(result);
        return;
      }
      _finished = true;
      if (elapsed < minVoiceMessageDuration) {
        await _backend.discard(result);
        if (mounted) {
          widget.onClosed('Voice message too short — record at least a second');
        }
        return;
      }
      if (result == null || result.isEmpty) {
        if (mounted) widget.onClosed('Recording failed');
        return;
      }
      final bytes = await _backend.readAndDelete(result);
      if (_disposed || !mounted) return;
      if (bytes.isEmpty) {
        widget.onClosed('Recording failed');
        return;
      }
      widget.onRecorded(
        PendingAttachment.fromBytes(
          name: voiceMessageFilename(
            startedAt,
            voiceMessageExtension(encoder, web: _isWeb),
          ),
          bytes: bytes,
          platformMimeType: voiceMessageMimeType(encoder, web: _isWeb),
        ),
      );
    } catch (e) {
      _finished = true;
      if (!_disposed && mounted) {
        widget.onClosed('Recording failed: $e');
      }
    } finally {
      _stopping = false;
      if (_disposed) {
        unawaited(_releaseBackend(cancel: false));
      }
    }
  }

  Future<void> _discard() async {
    if (_finished || _stopping || _discarding) return;
    _stopTimers();
    _finished = true;
    final shouldCancel = _nativeStarted;
    _nativeStarted = false;
    _discarding = true;
    if (mounted) setState(() {});
    try {
      if (shouldCancel) {
        try {
          await _backend.cancel();
        } catch (_) {
          // Nothing was being recorded; discarding is still what the user wants.
        }
      }
      if (!_disposed && mounted) {
        widget.onClosed(null);
      }
    } finally {
      _discarding = false;
      if (_disposed) {
        unawaited(_releaseBackend(cancel: false));
      }
    }
  }

  void _close(String error) {
    if (_finished || _disposed) return;
    _finished = true;
    _stopTimers();
    if (mounted) widget.onClosed(error);
  }

  void _stopTimers() {
    _ticker?.cancel();
    _ticker = null;
    unawaited(_amplitude?.cancel());
    _amplitude = null;
  }

  Future<void> _releaseBackend({
    required bool cancel,
    String? discardPath,
  }) async {
    if (_backendDisposed) return;
    _backendDisposed = true;
    if (cancel) {
      try {
        await _backend.cancel();
      } catch (_) {}
    }
    if (discardPath != null && discardPath.isNotEmpty) {
      await _backend.discard(discardPath);
    }
    try {
      await _backend.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _finished = true;
    _stopTimers();
    if (!_startInFlight && !_stopping && !_discarding) {
      final shouldCancel = _nativeStarted;
      _nativeStarted = false;
      unawaited(_releaseBackend(cancel: shouldCancel));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final recording = _startedAt != null && !_finished && !_stopping;
    final canDiscard = !_finished && !_stopping && !_discarding;
    return Row(
      key: const Key('voice-message-recorder'),
      children: [
        IconButton(
          key: const Key('voice-message-discard'),
          tooltip: 'Discard',
          onPressed: canDiscard ? _discard : null,
          icon: Icon(Icons.delete_outline, size: 20, color: colors.red),
        ),
        Icon(
          Icons.fiber_manual_record,
          size: 12,
          color: recording ? colors.red : colors.gray,
        ),
        const SizedBox(width: 6),
        Text(
          recording ? formatRecordingDuration(_elapsed) : 'Starting…',
          style: theme.textTheme.bodyLarge!.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: recording ? _level : 0,
              minHeight: 4,
              backgroundColor: colors.gray.withValues(alpha: 0.3),
              color: colors.green,
            ),
          ),
        ),
        IconButton(
          key: const Key('voice-message-send'),
          tooltip: 'Send voice message',
          onPressed: recording ? _send : null,
          icon: Icon(
            Icons.send,
            size: 20,
            color: recording ? colors.dirtyWhite : colors.gray,
          ),
        ),
      ],
    );
  }
}
