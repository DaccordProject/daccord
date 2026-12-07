import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:bonfire/features/messaging/utils/voice_message.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/shared/utils/download_attachment.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Thin seam over [AudioPlayer] so [InlineAudioPlayer] can lazily create its
/// native player on first play and be widget-tested without platform channels.
@visibleForTesting
abstract interface class InlineAudioBackend {
  Stream<Duration> get onPositionChanged;
  Stream<Duration> get onDurationChanged;
  Stream<PlayerState> get onPlayerStateChanged;
  Stream<void> get onPlayerComplete;
  Future<void> play(Source source);
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

class _AudioPlayersBackend implements InlineAudioBackend {
  final AudioPlayer _player = AudioPlayer();

  @override
  Stream<Duration> get onPositionChanged => _player.onPositionChanged;

  @override
  Stream<Duration> get onDurationChanged => _player.onDurationChanged;

  @override
  Stream<PlayerState> get onPlayerStateChanged => _player.onPlayerStateChanged;

  @override
  Stream<void> get onPlayerComplete => _player.onPlayerComplete;

  @override
  Future<void> play(Source source) => _player.play(source);

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

/// A compact inline audio player for an audio attachment. The source and native
/// player are created lazily on first play; play/pause and a seek slider are
/// exposed.
class InlineAudioPlayer extends StatefulWidget {
  const InlineAudioPlayer({
    super.key,
    required this.url,
    required this.filename,
    this.bytes,
    @visibleForTesting this.backendFactory,
  });

  final String url;
  final String filename;
  final Uint8List? bytes;

  @visibleForTesting
  final InlineAudioBackend Function()? backendFactory;

  @override
  State<InlineAudioPlayer> createState() => _InlineAudioPlayerState();
}

class _InlineAudioPlayerState extends State<InlineAudioPlayer> {
  InlineAudioBackend? _player;
  final List<StreamSubscription<dynamic>> _subs = [];
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _started = false;

  /// A download in flight. `_progress` is null while the total size is unknown
  /// (no `Content-Length`), which renders as an indeterminate spinner.
  bool _downloading = false;
  double? _progress;

  /// The last failure, shown inline under the transport row until the next
  /// attempt. Cleared on retry so a stale message can't outlive its cause.
  String? _downloadError;
  String? _playbackError;

  InlineAudioBackend _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final player = widget.backendFactory?.call() ?? _AudioPlayersBackend();
    _player = player;
    _subs.add(
      player.onPositionChanged.listen((p) {
        if (mounted) setState(() => _position = p);
      }),
    );
    _subs.add(
      player.onDurationChanged.listen((d) {
        if (mounted) setState(() => _duration = d);
      }),
    );
    _subs.add(
      player.onPlayerStateChanged.listen((s) {
        if (mounted) setState(() => _playing = s == PlayerState.playing);
      }),
    );
    _subs.add(
      player.onPlayerComplete.listen((_) {
        if (mounted) {
          setState(() {
            _playing = false;
            _started = false;
            _position = Duration.zero;
          });
        }
      }),
    );
    return player;
  }

  void _releasePlayer() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    final player = _player;
    _player = null;
    if (player != null) {
      unawaited(_disposePlayer(player));
    }
  }

  Future<void> _disposePlayer(InlineAudioBackend player) async {
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }

  @override
  void didUpdateWidget(InlineAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        !identical(oldWidget.bytes, widget.bytes)) {
      _releasePlayer();
      _position = Duration.zero;
      _duration = Duration.zero;
      _playing = false;
      _started = false;
      _playbackError = null;
    }
  }

  @override
  void dispose() {
    _releasePlayer();
    super.dispose();
  }

  Future<void> _toggle() async {
    // On iOS, audioplayers deactivates the shared AVAudioSession when playback
    // finishes, which interrupts an active LiveKit call's audio (#323).
    if (!_playing &&
        soundManager.voiceSessionActive &&
        !SoundManager.allowsOneShotInCall(
          platform: defaultTargetPlatform,
          isWeb: kIsWeb,
        )) {
      setState(() => _playbackError = 'Leave the voice call to play audio');
      return;
    }
    try {
      final player = _ensurePlayer();
      if (_playbackError != null) {
        setState(() => _playbackError = null);
      }
      if (_playing) {
        await player.pause();
      } else if (!_started) {
        _started = true;
        await player.play(
          widget.bytes == null
              ? UrlSource(widget.url)
              : BytesSource(widget.bytes!),
        );
      } else {
        await player.resume();
      }
    } catch (_) {
      _started = false;
      if (mounted) {
        setState(() {
          _playing = false;
          _playbackError = 'Could not play audio';
        });
      }
    }
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _progress = null;
      _downloadError = null;
    });

    final result = widget.bytes != null
        ? await saveAttachmentBytes(widget.bytes!, filename: widget.filename)
        : await downloadAttachment(
            widget.url,
            filename: widget.filename,
            // Throttling isn't needed here: progress arrives per HTTP chunk, and the
            // player is a small widget in an already-scrolling list.
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          );

    if (!mounted) return;
    setState(() {
      _downloading = false;
      _progress = null;
      _downloadError = result.error;
    });

    switch (result.outcome) {
      case DownloadOutcome.saved:
        _confirmSaved(result);
      case DownloadOutcome.handedToBrowser:
      case DownloadOutcome.cancelled:
      case DownloadOutcome.failed:
        // Browser downloads report themselves, cancelling is the user's own
        // doing, and failures render inline via [_downloadError].
        break;
    }
  }

  /// Confirms a completed save, offering to reveal the file where the platform
  /// has a file manager to open.
  void _confirmSaved(DownloadResult result) {
    final path = result.path;
    final reveal = result.canReveal && canRevealDownloads;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          reveal ? 'Saved to ${_folderOf(path!)}' : 'Saved ${widget.filename}',
        ),
        action: reveal
            ? SnackBarAction(
                label: 'Show in folder',
                onPressed: () => revealDownloadedFile(path!),
              )
            : null,
      ),
    );
  }

  /// The containing folder's name, for a confirmation that says where the file
  /// went without spilling the user's full home path into the UI.
  String _folderOf(String path) {
    final parts = path.split(RegExp(r'[/\\]'))..removeLast();
    return parts.isEmpty || parts.last.isEmpty ? 'your downloads' : parts.last;
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final theme = Theme.of(context);
    final maxMs = _duration.inMilliseconds;
    final voiceMessage = isVoiceMessageFilename(widget.filename);
    final value = maxMs == 0
        ? 0.0
        : _position.inMilliseconds.clamp(0, maxMs).toDouble();
    final errorText = _playbackError ?? _downloadError;
    return Container(
      constraints: const BoxConstraints(maxWidth: 360),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.darkGray,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                voiceMessage ? Icons.mic : Icons.audiotrack,
                size: 16,
                color: colors.dirtyWhite,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  voiceMessage ? 'Voice message' : widget.filename,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: colors.dirtyWhite,
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                iconSize: 28,
                tooltip: _playing ? 'Pause' : 'Play',
                onPressed: _toggle,
                icon: Icon(
                  _playing ? Icons.pause_circle : Icons.play_circle,
                  color: colors.primary,
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    overlayShape: SliderComponentShape.noOverlay,
                  ),
                  child: Slider(
                    value: value,
                    max: maxMs == 0 ? 1 : maxMs.toDouble(),
                    onChanged: maxMs == 0
                        ? null
                        : (v) {
                            final player = _player;
                            if (player != null) {
                              unawaited(
                                player
                                    .seek(Duration(milliseconds: v.toInt()))
                                    .catchError((_) {}),
                              );
                            }
                          },
                  ),
                ),
              ),
              Text(
                '${_fmt(_position)} / ${_fmt(_duration)}',
                style: theme.textTheme.labelSmall!.copyWith(color: colors.gray),
              ),
              const SizedBox(width: 2),
              // Sized to match the IconButton it swaps places with, so the row
              // doesn't reflow when a download starts.
              SizedBox(
                width: 32,
                height: 32,
                child: _downloading
                    ? Center(
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            value: _progress,
                            color: colors.primary,
                          ),
                        ),
                      )
                    : IconButton(
                        iconSize: 18,
                        padding: EdgeInsets.zero,
                        splashRadius: 16,
                        tooltip: 'Download',
                        onPressed: _download,
                        icon: Icon(
                          Icons.download_outlined,
                          color: colors.dirtyWhite,
                        ),
                      ),
              ),
              const SizedBox(width: 2),
            ],
          ),
          if (errorText != null)
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 8, bottom: 4),
              child: Text(
                errorText,
                style: theme.textTheme.labelSmall!.copyWith(color: colors.red),
              ),
            ),
        ],
      ),
    );
  }
}
