import 'package:accordkit/accordkit.dart' show AccordVoiceState;
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/features/channels/controllers/dm_channels.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/call.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart'
    show VoiceSession;
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show screenShareCapturesApp;
import 'package:bonfire/features/voice/views/voice_view.dart'
    show showFullScreenVoice, voiceFullScreenOpen;
import 'package:bonfire/theme/theme.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:livekit_client/livekit_client.dart' show VideoTrack;

/// A small, draggable picture-in-picture window that floats over the app while
/// connected to a voice channel that has active video, but only when the user
/// has navigated away from that channel. Tapping it jumps back to the call
/// (reference: `video_pip.gd`).
///
/// DM/group-DM calls (`spaceId == null`) reopen by pushing the full-screen
/// call view rather than through [onOpen], since a DM channel can't be opened
/// as a space channel.
///
/// Designed to be dropped directly into a [Stack] (it returns a [Positioned]).
class VoicePipOverlay extends ConsumerStatefulWidget {
  const VoicePipOverlay({
    super.key,
    required this.shownChannelId,
    required this.onOpen,
    this.previewBuilder,
  });

  /// The channel currently on screen. The PiP hides while the voice channel is
  /// the one being viewed (the full voice view is already showing).
  final String? shownChannelId;

  /// Jumps to the voice channel ([channelId], [spaceId]) when the PiP is
  /// tapped. Only used for space voice channels; a DM call reopens itself.
  final void Function(String channelId, String spaceId) onOpen;

  /// Overrides the video preview, returning null for "no video to show".
  /// Exists purely so widget tests can exercise the PiP: a LiveKit
  /// [VideoTrack] can't be constructed without a live room.
  @visibleForTesting
  final Widget? Function()? previewBuilder;

  @override
  ConsumerState<VoicePipOverlay> createState() => _VoicePipOverlayState();
}

class _VoicePipOverlayState extends ConsumerState<VoicePipOverlay> {
  // Top-left position of the PiP. Null until first laid out (then anchored to
  // the bottom-right corner).
  Offset? _pos;

  static const double _w = 200;
  static const double _h = 124;
  static const double _margin = 12;

  @override
  void initState() {
    super.initState();
    voiceFullScreenOpen.addListener(_onFullScreenChanged);
  }

  @override
  void dispose() {
    voiceFullScreenOpen.removeListener(_onFullScreenChanged);
    super.dispose();
  }

  void _onFullScreenChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final voice = ref.watch(voiceControllerProvider);
    // Rebuild as tracks come and go.
    ref.watch(voiceControllerProvider.select((v) => v.tick));

    final channelId = voice.channelId;
    final spaceId = voice.spaceId;
    final viewingVoice =
        channelId != null && widget.shownChannelId == channelId;
    if (!voice.isConnected || channelId == null || viewingVoice) {
      return const SizedBox.shrink();
    }

    final preview = _preview();
    if (preview == null) return const SizedBox.shrink();

    final size = MediaQuery.of(context).size;
    final pos = _clamp(
      _pos ?? Offset(size.width - _w - _margin, size.height - _h - _margin * 2),
      size,
    );

    final colors = BonfireThemeExtension.of(context);
    return Positioned(
      left: pos.dx,
      top: pos.dy,
      child: GestureDetector(
        onTap: () => _open(channelId, spaceId),
        onPanUpdate: (d) => setState(() => _pos = _clamp(pos + d.delta, size)),
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: _w,
            height: _h,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.black, child: preview),
                Positioned(
                  right: 2,
                  top: 2,
                  child: Material(
                    color: Colors.black54,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'Disconnect',
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      onPressed: () => ref
                          .read(callControllerProvider.notifier)
                          .hangUp(channelId, spaceId),
                      icon: Icon(Icons.call_end, color: colors.red),
                    ),
                  ),
                ),
                const Positioned(
                  left: 4,
                  bottom: 4,
                  child: Icon(
                    Icons.open_in_full,
                    size: 14,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Reopens the call the PiP is previewing.
  void _open(String channelId, String? spaceId) {
    if (spaceId != null) {
      widget.onOpen(channelId, spaceId);
      return;
    }
    showFullScreenVoice(
      context,
      channelId: channelId,
      spaceId: null,
      channelName: _dmTitle(channelId),
    );
  }

  /// The DM/group-DM channel's display name: its custom name if it has one,
  /// otherwise the other participants' names.
  String _dmTitle(String channelId) {
    final serverKey = ref.read(voiceControllerProvider).serverKey ?? '';
    final channel = ref
        .read(dmChannelsControllerProvider(serverKey))
        ?.firstWhereOrNull((c) => c.id == channelId);
    if (channel == null) return 'Call';
    return dmChannelTitle(
      channel,
      ref.readUserId(),
      fallback: 'Call',
      users: ref.read(accordUsersControllerProvider(serverKey)),
    );
  }

  /// The PiP's content: the first available video track, or null when there's
  /// nothing to preview (which hides the PiP entirely).
  Widget? _preview() {
    // A full-screen call view is rendering the video; a second renderer on
    // the same track crashes flutter_webrtc on Windows.
    if (voiceFullScreenOpen.value > 0) return null;
    final override = widget.previewBuilder;
    if (override != null) return override();
    final track = _firstVideoTrack();
    if (track == null) return null;
    return lk.VideoTrackRenderer(track, fit: lk.VideoViewFit.contain);
  }

  Offset _clamp(Offset p, Size screen) {
    final maxX = (screen.width - _w - _margin).clamp(_margin, double.infinity);
    final maxY = (screen.height - _h - _margin).clamp(_margin, double.infinity);
    return Offset(p.dx.clamp(_margin, maxX), p.dy.clamp(_margin, maxY));
  }

  /// The first available video track to preview: our own screen-share or
  /// camera first, otherwise any remote participant's screen/camera.
  VideoTrack? _firstVideoTrack() {
    final session = ref.read(voiceControllerProvider.notifier).session;
    if (session == null) return null;
    final voice = ref.read(voiceControllerProvider);
    final channelId = voice.channelId;
    final serverKey = voice.serverKey;
    final states = channelId == null || serverKey == null
        ? const <AccordVoiceState>[]
        : voiceStatesFor(
            ref.read(voiceStatesControllerProvider(serverKey)),
            channelId,
          );
    return selectPipVideoTrack(
      session: session,
      myId: ref.readUserId(),
      states: states,
    );
  }
}

/// Picks the first live (unmuted) video track to preview in the PiP: our own
/// screen-share or camera first, otherwise any remote participant's screen or
/// camera. Follows LiveKit's live tracks rather than lagging voice-state flags.
@visibleForTesting
VideoTrack? selectPipVideoTrack({
  required VoiceSession? session,
  required String? myId,
  required Iterable<AccordVoiceState> states,
}) {
  if (session == null) return null;
  final localScreen = session.localScreenTrack;
  if (localScreen != null && !screenShareCapturesApp) return localScreen;
  final localCamera = session.localCameraTrack;
  if (localCamera != null) return localCamera;

  for (final vs in states) {
    if (vs.userId == myId) continue;
    final screen = session.remoteScreenTrack(vs.userId);
    if (screen != null) return screen;
    final camera = session.remoteCameraTrack(vs.userId);
    if (camera != null) return camera;
  }
  return null;
}
