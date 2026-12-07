import 'dart:async' show unawaited;

import 'package:accordkit/accordkit.dart'
    show AccordMember, AccordUser, AccordVoiceState;
import 'package:bonfire/shared/utils/client_access.dart';
import 'package:bonfire/features/member/controllers/accord_members.dart';
import 'package:bonfire/features/member/utils/member_display.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/user/controllers/accord_users.dart';
import 'package:bonfire/features/voice/controllers/call.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/voice_session.dart'
    show VoiceSession;
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/features/voice/utils/participant_display.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart'
    show SpotlightKey, screenShareCapturesApp;
import 'package:bonfire/features/voice/views/push_to_talk_button.dart';
import 'package:bonfire/features/voice/views/screen_share_picker.dart';
import 'package:bonfire/features/voice/views/stage_view.dart';
import 'package:bonfire/features/voice/views/user_volume_menu.dart';
import 'package:bonfire/features/voice/views/voice_moderation_menu.dart';
import 'package:bonfire/features/voice/views/voice_settings_screen.dart';
import 'package:bonfire/features/voice/views/voice_text_panel.dart';
import 'package:bonfire/shared/components/horizontal_wheel_scroll.dart';
import 'package:bonfire/shared/utils/platform.dart';
import 'package:bonfire/shared/utils/rest_result_ext.dart';
import 'package:bonfire/theme/theme.dart';
import 'package:bonfire/features/member/views/accord_member_avatar.dart';
import 'package:bonfire/features/voice/views/voice_lobby.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrack;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:universal_platform/universal_platform.dart';
import 'package:window_manager/window_manager.dart';

/// Whether the voice view in the message pane fills the window. Full screen
/// happens in place — the home screen hides everything around the view —
/// rather than by pushing a second view: building a second set of video
/// renderers (and tearing one down) crashes the Flutter engine on Windows.
final voiceViewExpanded = ValueNotifier<bool>(false);

bool _escapeHandlerRegistered = false;

/// Expands the voice view to fill the window (and the screen, on desktop), or
/// restores it.
Future<void> setVoiceViewExpanded(bool expanded) async {
  if (!expanded && _escapeHandlerRegistered) {
    HardwareKeyboard.instance.removeHandler(_escapeExitsFullScreen);
    _escapeHandlerRegistered = false;
  }
  if (voiceViewExpanded.value == expanded) return;
  voiceViewExpanded.value = expanded;
  // Esc leaves full screen wherever keyboard focus is.
  if (expanded && !_escapeHandlerRegistered) {
    HardwareKeyboard.instance.addHandler(_escapeExitsFullScreen);
    _escapeHandlerRegistered = true;
  }
  if (_hasDesktopWindow) {
    try {
      await windowManager.setFullScreen(expanded);
    } catch (e) {
      debugPrint('Voice full screen failed: $e');
    }
  }
}

bool _escapeExitsFullScreen(KeyEvent event) {
  if (!voiceViewExpanded.value) return false;
  if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
    return false;
  }
  unawaited(setVoiceViewExpanded(false));
  return true;
}

bool get _hasDesktopWindow =>
    !kIsWeb &&
    (UniversalPlatform.isWindows ||
        UniversalPlatform.isLinux ||
        UniversalPlatform.isMacOS);

/// How many pushed full-screen voice views are open. While one is, any views
/// under it (and the PiP) stop rendering video: flutter_webrtc on Windows
/// crashes when one track feeds two renderers and one of them is torn down.
final voiceFullScreenOpen = ValueNotifier<int>(0);

class _FullScreenVoiceRoute extends MaterialPageRoute<void> {
  _FullScreenVoiceRoute({required super.builder}) {
    voiceFullScreenOpen.value += 1;
  }

  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    // Deferred because [dispose] runs during widget tree teardown, when
    // notifying listeners synchronously would call setState on a locked tree.
    Future.microtask(() {
      final next = voiceFullScreenOpen.value - 1;
      voiceFullScreenOpen.value = next < 0 ? 0 : next;
    });
  }

  @override
  void dispose() {
    release();
    super.dispose();
  }
}

/// Presents the voice channel full-screen as its own route, rendering
/// [VoiceChannelView] in [VoiceChannelView.fullScreen] mode so its header
/// shows a "minimize" button that pops back.
Future<void> showFullScreenVoice(
  BuildContext context, {
  required String channelId,
  required String? spaceId,
  required String? channelName,
}) {
  final route = _FullScreenVoiceRoute(
    builder: (_) => Scaffold(
      body: SafeArea(
        child: VoiceChannelView(
          channelId: channelId,
          spaceId: spaceId,
          channelName: channelName,
          fullScreen: true,
        ),
      ),
    ),
  );
  try {
    return Navigator.of(context).push(route);
  } catch (_) {
    route.release();
    rethrow;
  }
}

/// The voice channel screen shown in the message pane: a header, the video
/// grid (one tile per participant, camera/screen tracks or an initials
/// placeholder), an optional side text-chat panel, and a control bar
/// (reference: `main_window_voice_view.gd`).
class VoiceChannelView extends ConsumerStatefulWidget {
  const VoiceChannelView({
    super.key,
    required this.channelId,
    required this.spaceId,
    required this.channelName,
    this.fullScreen = false,
    this.videoBuilder,
  });

  final String channelId;
  final String? spaceId;
  final String? channelName;

  /// Whether this is the pushed full-screen presentation (see
  /// [showFullScreenVoice]). Swaps the header's maximize button for a minimize
  /// button that pops the route.
  final bool fullScreen;

  /// Overrides [lk.VideoTrackRenderer] in widget tests, where a native WebRTC
  /// renderer plugin is unavailable.
  @visibleForTesting
  final Widget Function(VideoTrack track, bool isScreen)? videoBuilder;

  @override
  ConsumerState<VoiceChannelView> createState() => _VoiceChannelViewState();
}

class _VoiceChannelViewState extends ConsumerState<VoiceChannelView> {
  SpotlightKey? _spotlightKey;

  /// One global key per video tile of this view, so a tile moving between the
  /// grid and the spotlight is moved, not rebuilt: rebuilding tears down and
  /// recreates its video renderer, which crashes the engine on Windows.
  final _tileKeys = <String, GlobalKey>{};

  /// Whether the strip of other participants under the spotlighted tile is
  /// folded away so a watched stream can fill the body edge-to-edge.
  bool _stripHidden = false;

  /// Whether the voice text-chat panel is open. Defaults open in full-screen and
  /// in the lobby, and closed for a call already in progress in the narrower
  /// message-pane presentation; the header toggle then wins until the view
  /// switches to another channel.
  late bool _chatOpen = _defaultChatOpen();

  /// Below this width the chat panel takes over the body instead of sitting
  /// beside the video grid.
  static const double _sidePanelBreakpoint = 720;

  bool _defaultChatOpen() {
    final connectedHere =
        ref.read(voiceControllerProvider).channelId == widget.channelId;
    return widget.fullScreen || !connectedHere;
  }

  @override
  void dispose() {
    // Leaving the voice view (another channel, another space) ends full
    // screen; scheduled because the home screen rebuilds on it.
    if (!widget.fullScreen && voiceViewExpanded.value) {
      Future.microtask(() => setVoiceViewExpanded(false));
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant VoiceChannelView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The message pane reuses one [VoiceChannelView] across channel switches, so
    // per-channel view state has to be re-derived rather than carried over.
    if (oldWidget.channelId != widget.channelId) {
      _spotlightKey = null;
      _stripHidden = false;
      _chatOpen = _defaultChatOpen();
      _tileKeys.clear();
    }
  }

  /// Whether this is a DM/group-DM call (no parent space). DM calls layer the
  /// ring/accept/decline signaling on top of the plain voice session.
  bool get _isDmCall => widget.spaceId == null;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final connectedHere = ref.watch(
      voiceControllerProvider.select((v) => v.channelId == widget.channelId),
    );

    // A DM call presented full-screen pops itself once the call ends (we leave,
    // the peer declines, or the room empties) rather than stranding the user on
    // an un-rejoinable DM lobby.
    if (widget.fullScreen && _isDmCall) {
      ref.listen(voiceControllerProvider.select((v) => v.channelId), (
        prev,
        next,
      ) {
        if (prev == widget.channelId && next != widget.channelId && mounted) {
          Navigator.of(context).maybePop();
        }
      });
    }

    final ringing =
        _isDmCall &&
        connectedHere &&
        ref.watch(
          callControllerProvider.select(
            (s) => s.outgoingChannelId == widget.channelId,
          ),
        );

    return Container(
      color: colors.background,
      child: Column(
        children: [
          _header(context, colors),
          if (ringing) _RingingBanner(name: widget.channelName),
          Expanded(child: _body(connectedHere)),
          if (connectedHere)
            _ControlBar(channelId: widget.channelId, spaceId: widget.spaceId),
        ],
      ),
    );
  }

  Widget _body(bool connectedHere) {
    final primary = connectedHere
        ? _ConnectedBody(
            tileKeys: _tileKeys,
            channelId: widget.channelId,
            spaceId: widget.spaceId,
            edgeToEdge: widget.fullScreen,
            fullScreen: widget.fullScreen,
            videoBuilder: widget.videoBuilder,
            spotlightKey: _spotlightKey,
            onToggleSpotlight: (key) => setState(
              () => _spotlightKey = _spotlightKey == key ? null : key,
            ),
            stripHidden: _stripHidden,
            onToggleStrip: () => setState(() => _stripHidden = !_stripHidden),
          )
        : VoiceLobbyBody(
            channelId: widget.channelId,
            spaceId: widget.spaceId,
            channelName: widget.channelName,
          );

    if (!_chatOpen) return primary;

    final chat = VoiceTextPanel(
      channelId: widget.channelId,
      spaceId: widget.spaceId,
      channelName: widget.channelName,
      onClose: () => setState(() => _chatOpen = false),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // Wide: chat sits beside the video grid / lobby.
        if (constraints.maxWidth >= _sidePanelBreakpoint) {
          return Row(
            children: [
              Expanded(child: primary),
              // Wide enough for the full message pane's chrome (avatar gutter,
              // reactions, floating action bar) to stay readable.
              SizedBox(width: 340, child: chat),
            ],
          );
        }
        // Narrow, in a call: chat takes over the body. The video grid is the
        // thing being traded away, and every call control still lives in the
        // control bar below.
        if (connectedHere) return chat;
        // Narrow, in the lobby: chat still takes the body, but the participants
        // and the Join button stay pinned above it.
        return Column(
          children: [
            VoiceLobbyBody(
              channelId: widget.channelId,
              spaceId: widget.spaceId,
              channelName: widget.channelName,
              compact: true,
            ),
            Expanded(child: chat),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, BonfireThemeExtension colors) {
    return Container(
      height: 48,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: 16, right: 4),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.foreground, width: 1)),
      ),
      child: Row(
        children: [
          Icon(
            watchIsStage(ref, widget.spaceId, widget.channelId)
                ? Icons.podcasts
                : Icons.volume_up,
            size: 18,
            color: colors.dirtyWhite,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              widget.channelName ?? '',
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          IconButton(
            tooltip: _chatOpen ? 'Hide chat' : 'Show chat',
            onPressed: () => setState(() => _chatOpen = !_chatOpen),
            icon: Icon(
              _chatOpen ? Icons.chat_bubble : Icons.chat_bubble_outline,
              size: 18,
              color: _chatOpen ? colors.primary : colors.dirtyWhite,
            ),
          ),
          if (widget.fullScreen || _isDmCall)
            IconButton(
              tooltip: widget.fullScreen ? 'Exit full screen' : 'Full screen',
              onPressed: () {
                if (widget.fullScreen) {
                  Navigator.of(context).maybePop();
                } else {
                  showFullScreenVoice(
                    context,
                    channelId: widget.channelId,
                    spaceId: widget.spaceId,
                    channelName: widget.channelName,
                  );
                }
              },
              icon: Icon(
                widget.fullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
                size: 20,
                color: colors.dirtyWhite,
              ),
            )
          else
            ValueListenableBuilder<bool>(
              valueListenable: voiceViewExpanded,
              builder: (context, expanded, _) => IconButton(
                key: const Key('voice-full-screen'),
                tooltip: expanded ? 'Exit full screen (Esc)' : 'Full screen',
                onPressed: () => unawaited(setVoiceViewExpanded(!expanded)),
                icon: Icon(
                  expanded ? Icons.fullscreen_exit : Icons.fullscreen,
                  size: 20,
                  color: colors.dirtyWhite,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A thin banner shown while an outgoing DM call is still ringing (the callee
/// hasn't joined yet).
class _RingingBanner extends StatelessWidget {
  const _RingingBanner({required this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: colors.foreground,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.dirtyWhite,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              name == null || name!.isEmpty ? 'Calling…' : 'Calling $name…',
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium!.copyWith(color: colors.dirtyWhite),
            ),
          ),
        ],
      ),
    );
  }
}

/// A renderable tile: either a video track or a placeholder for [userId].
class _Tile {
  const _Tile({
    required this.userId,
    required this.name,
    required this.avatarUrl,
    required this.bg,
    required this.track,
    required this.isScreen,
    required this.muted,
    this.previewHidden = false,
    this.watching = true,
  });

  final String userId;
  final String name;
  final String? avatarUrl;
  final Color bg;
  final VideoTrack? track;
  final bool isScreen;
  final bool muted;

  /// True for our own screen share on Android/iOS, where rendering the local
  /// capture track would film itself in an endless mirror loop. A card stands
  /// in instead of [lk.VideoTrackRenderer].
  final bool previewHidden;

  /// False for a peer's screen share we haven't chosen to watch: the tile
  /// offers a "Watch stream" button instead of the video.
  final bool watching;

  String get tileKey => '$userId:$isScreen';

  /// Identifies this tile by `(userId, isScreen)` so spotlighting a user's
  /// screen share selects the screen tile rather than their camera/avatar tile.
  SpotlightKey get spotlightKey => (userId: userId, isScreen: isScreen);
}

/// The in-call body: the video grid (or spotlight + strip).
class _ConnectedBody extends ConsumerWidget {
  const _ConnectedBody({
    required this.tileKeys,
    required this.channelId,
    required this.spaceId,
    required this.spotlightKey,
    required this.onToggleSpotlight,
    this.only,
    this.edgeToEdge = false,
    this.stripHidden = false,
    this.onToggleStrip,
    this.fullScreen = false,
    this.videoBuilder,
  });

  /// The owning view's tile keys (see `_VoiceChannelViewState._tileKeys`).
  final Map<String, GlobalKey> tileKeys;

  /// This is the pushed full-screen view, the one that keeps rendering video
  /// while it is open (see [voiceFullScreenOpen]).
  final bool fullScreen;

  final Widget Function(VideoTrack track, bool isScreen)? videoBuilder;

  final String channelId;
  final String? spaceId;
  final SpotlightKey? spotlightKey;
  final ValueChanged<SpotlightKey> onToggleSpotlight;

  /// Drop the gutter and rounded corners around the spotlighted tile (full
  /// screen).
  final bool edgeToEdge;

  /// Whether the participant strip under the spotlighted tile is folded away.
  final bool stripHidden;
  final VoidCallback? onToggleStrip;

  /// Only these participants get tiles (a stage's speakers); everyone when
  /// null. When set, the body is laid out as a plain call grid.
  final Set<String>? only;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Rebuild on any room change (track added/removed, speaker changes).
    ref.watch(voiceControllerProvider.select((v) => v.tick));
    final activeServerKey = ref.watchActiveServerKey();
    final serverKey = activeServerKey ?? '';
    final voiceServerKey = ref.watch(
      voiceControllerProvider.select((v) => v.serverKey),
    );
    final volumeServerKey = voiceServerKey ?? activeServerKey;
    final states =
        ref
            .watch(
              voiceStatesControllerProvider(
                serverKey,
              ).select((cache) => cache[channelId]),
            )
            ?.values ??
        const [];
    final speaking = ref.watch(
      voiceControllerProvider.select((v) => v.speakingUserIds),
    );
    final members = spaceId == null
        ? null
        : ref.watch(accordMembersControllerProvider(serverKey, spaceId!));
    final users = ref.watch(accordUsersControllerProvider(serverKey));
    final cdnUrl = ref.watchCdnUrl();
    final myId = ref.watchUserId();
    final session = ref.read(voiceControllerProvider.notifier).session;
    final stage = only == null && watchIsStage(ref, spaceId, channelId);
    if (stage && spaceId != null) {
      final speakers = stageSpeakers(states);
      return StageView(
        channelId: channelId,
        spaceId: spaceId!,
        speakers: speakers,
        speakersGrid: _ConnectedBody(
          tileKeys: tileKeys,
          channelId: channelId,
          spaceId: spaceId,
          spotlightKey: spotlightKey,
          onToggleSpotlight: onToggleSpotlight,
          edgeToEdge: edgeToEdge,
          stripHidden: stripHidden,
          onToggleStrip: onToggleStrip,
          fullScreen: fullScreen,
          videoBuilder: videoBuilder,
          only: {for (final s in speakers) s.userId},
        ),
      );
    }

    final tiles = _buildTiles(
      states: only == null
          ? states
          : states.where((s) => only!.contains(s.userId)),
      members: members,
      users: users,
      cdnUrl: cdnUrl,
      ensure: ref
          .read(accordUsersControllerProvider(serverKey).notifier)
          .ensure,
      myId: myId,
      session: session,
    );

    if (tiles.isEmpty) {
      return const Center(child: Text('Connecting…'));
    }

    final moderation = watchVoiceModerationContext(
      ref,
      spaceId,
      channelId: channelId,
    );
    final voice = ref.read(voiceControllerProvider.notifier);
    Widget tileWidget(_Tile t, {bool square = false}) {
      final rights = moderation.rightsFor(t.userId);
      final canAdjustVolume = volumeServerKey != null && t.userId != myId;
      final canModerate = spaceId != null && rights.any;
      final openVolume = !canAdjustVolume
          ? null
          : (Offset? position) => showUserVolumeMenu(
              context,
              serverKey: volumeServerKey,
              userId: t.userId,
              name: t.name,
              globalPosition: position,
              stream: t.isScreen,
            );
      final openMenu = canModerate
          ? (Offset? position) => showVoiceModerationMenu(
              context,
              serverKey: serverKey,
              spaceId: spaceId!,
              channelId: channelId,
              userId: t.userId,
              name: t.name,
              globalPosition: position,
              includeVolume: canAdjustVolume,
              volumeServerKey: volumeServerKey,
              stream: t.isScreen,
            )
          : openVolume;
      return _VideoTile(
        key: ValueKey(t.tileKey),
        videoKey: tileKeys.putIfAbsent(t.tileKey, GlobalKey.new),
        fullScreen: fullScreen,
        videoBuilder: videoBuilder,
        tile: t,
        speaking: speaking.contains(t.userId),
        spotlighted: spotlightKey == t.spotlightKey,
        square: square,
        onDoubleTap: t.isScreen && !t.watching
            ? null
            : () => onToggleSpotlight(t.spotlightKey),
        onToggleWatch: !t.isScreen || t.userId == myId
            ? null
            : () {
                // Stopping also drops the stream's spotlight: an unwatched
                // tile is only a "live" card and shouldn't fill the body.
                if (t.watching && spotlightKey == t.spotlightKey) {
                  onToggleSpotlight(t.spotlightKey);
                }
                unawaited(voice.setWatchingStream(t.userId, !t.watching));
              },
        onOpenVolume: openVolume,
        onOpenMenu: openMenu,
      );
    }

    // Spotlight a chosen tile (or an actively watched screen share, remote
    // first) above a strip. Unwatched peer streams stay in the grid as LIVE
    // cards.
    final spotlightIdx = spotlightKey != null
        ? tiles.indexWhere((t) => t.spotlightKey == spotlightKey)
        : _defaultSpotlight(tiles, myId);
    if (spotlightIdx >= 0 && tiles.length > 1) {
      return _SpotlightLayout(
        spotlight: tiles[spotlightIdx],
        rest: [
          for (var i = 0; i < tiles.length; i++)
            if (i != spotlightIdx) tiles[i],
        ],
        tileBuilder: tileWidget,
        edgeToEdge: edgeToEdge,
        stripHidden: stripHidden,
        onToggleStrip: onToggleStrip,
      );
    }

    return _GridLayout(tiles: tiles, tileBuilder: tileWidget);
  }

  /// Builds one [_Tile] per participant (plus one per active screen share) —
  /// pure data assembly, no widgets.
  List<_Tile> _buildTiles({
    required Iterable<AccordVoiceState> states,
    required Map<String, AccordMember>? members,
    required Map<String, AccordUser>? users,
    required String? cdnUrl,
    required void Function(String) ensure,
    required String? myId,
    required VoiceSession? session,
  }) {
    final tiles = <_Tile>[];
    for (final vs in states) {
      final isMe = vs.userId == myId;
      final display = participantDisplay(
        vs.userId,
        members: members,
        users: users,
        cdnUrl: cdnUrl,
        ensure: ensure,
      );
      // Follow LiveKit's tracks, not just the voice-state flags: a flag that
      // lags (or never arrives) used to hide a live camera or screen share.
      final VideoTrack? camera = session == null
          ? null
          : isMe
          ? session.localCameraTrack
          : session.remoteCameraTrack(vs.userId);
      tiles.add(
        _Tile(
          userId: vs.userId,
          name: display.name,
          avatarUrl: display.avatarUrl,
          bg: display.color,
          track: camera,
          isScreen: false,
          muted: vs.selfMute || vs.selfDeaf || vs.mute || vs.deaf || vs.suppress,
        ),
      );
      final hidePreview = isMe && screenShareCapturesApp;
      final VideoTrack? screen = hidePreview || session == null
          ? null
          : isMe
          ? session.localScreenTrack
          : session.remoteScreenTrack(vs.userId);
      // A peer's share stays unsubscribed until we watch it, so the tile
      // follows the publication (and the voice-state flag), not the track.
      final streaming =
          screen != null ||
          (vs.selfStream && (session != null || hidePreview)) ||
          (session != null && !isMe && session.remoteIsStreaming(vs.userId));
      if (streaming) {
        tiles.add(
          _Tile(
            userId: vs.userId,
            name: display.name,
            avatarUrl: display.avatarUrl,
            bg: display.color,
            track: screen,
            isScreen: true,
            muted: false,
            previewHidden: hidePreview,
            watching: isMe || (session?.isWatchingStream(vs.userId) ?? false),
          ),
        );
      }
    }
    return tiles;
  }
}

/// One spotlighted tile filling the body above a horizontal strip of the
/// remaining tiles. A chevron between them folds the strip away so a watched
/// stream can fill the body edge-to-edge; when folded, the chevron floats over
/// the video's bottom edge.
class _SpotlightLayout extends StatelessWidget {
  const _SpotlightLayout({
    required this.spotlight,
    required this.rest,
    required this.tileBuilder,
    this.edgeToEdge = false,
    this.stripHidden = false,
    this.onToggleStrip,
  });

  final _Tile spotlight;
  final List<_Tile> rest;
  final Widget Function(_Tile, {bool square}) tileBuilder;
  final bool edgeToEdge;
  final bool stripHidden;
  final VoidCallback? onToggleStrip;

  @override
  Widget build(BuildContext context) {
    final video = Padding(
      key: const Key('voice-spotlight-padding'),
      padding: EdgeInsets.all(edgeToEdge ? 0 : 8),
      child: tileBuilder(spotlight, square: edgeToEdge),
    );
    final chevron = onToggleStrip == null
        ? null
        : _StripChevron(hidden: stripHidden, onPressed: onToggleStrip!);
    final stripHeight = shouldUseDesktopLayout(context) ? 110.0 : 88.0;

    // Keep the spotlight in a fixed Column -> Expanded -> Stack slot across
    // strip toggles so an active VideoTrackRenderer is never recreated.
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              video,
              if (stripHidden && chevron != null)
                Positioned(left: 0, right: 0, bottom: 8, child: chevron),
            ],
          ),
        ),
        if (!stripHidden) ...[
          if (chevron != null) chevron,
          SizedBox(
            height: stripHeight,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: HorizontalWheelScroll(
                builder: (context, controller) => ListView(
                  controller: controller,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (final t in rest)
                      Padding(
                        padding: const EdgeInsets.all(4),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: tileBuilder(t),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Small centred chevron that folds the participant strip under the spotlighted
/// tile away and brings it back.
class _StripChevron extends StatelessWidget {
  const _StripChevron({required this.hidden, required this.onPressed});

  final bool hidden;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Tooltip(
        message: hidden ? 'Show participants' : 'Hide participants',
        child: Material(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: Key(hidden ? 'voice-strip-show' : 'voice-strip-hide'),
            borderRadius: BorderRadius.circular(12),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Icon(
                hidden ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                size: 20,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The plain participant grid; the column count steps up with the tile count.
class _GridLayout extends StatelessWidget {
  const _GridLayout({required this.tiles, required this.tileBuilder});

  final List<_Tile> tiles;
  final Widget Function(_Tile) tileBuilder;

  @override
  Widget build(BuildContext context) {
    final desktop = shouldUseDesktopLayout(context);
    final columns = !desktop
        ? (tiles.length <= 2 ? 1 : 2)
        : tiles.length <= 1
        ? 1
        : tiles.length <= 4
        ? 2
        : tiles.length <= 9
        ? 3
        : 4;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: GridView.count(
        crossAxisCount: columns,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: desktop ? 16 / 10 : 4 / 3,
        children: [for (final t in tiles) tileBuilder(t)],
      ),
    );
  }
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({
    super.key,
    required this.videoKey,
    required this.tile,
    required this.speaking,
    required this.spotlighted,
    required this.onDoubleTap,
    this.square = false,
    this.onToggleWatch,
    this.onOpenVolume,
    this.onOpenMenu,
    this.fullScreen = false,
    this.videoBuilder,
  });

  /// Stable key for the video renderer subtree so moving a tile between the
  /// grid and spotlight reparents the renderer without disposing it (or
  /// reparenting overlay-backed widgets like [Tooltip]).
  final GlobalKey videoKey;
  final bool fullScreen;
  final Widget Function(VideoTrack track, bool isScreen)? videoBuilder;
  final _Tile tile;
  final bool speaking;
  final bool spotlighted;
  final VoidCallback? onDoubleTap;
  final bool square;

  /// Starts or stops watching this peer's stream. Null for anything but a
  /// peer's screen tile.
  final VoidCallback? onToggleWatch;

  /// Opens the local volume menu from the stream Volume pill button.
  final void Function(Offset? position)? onOpenVolume;

  /// Opens the tile context menu (volume and/or moderation on right-click or
  /// long-press).
  final void Function(Offset? globalPosition)? onOpenMenu;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final initial = accordInitial(tile.name);
    final openVolume = onOpenVolume;
    final openMenu = onOpenMenu;
    final showVolume = tile.isScreen && openVolume != null;
    final showStopWatching =
        tile.isScreen && tile.watching && onToggleWatch != null;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(square ? 0 : 8),
        border: speaking
            ? Border.all(color: colors.green, width: 2)
            : spotlighted
            ? Border.all(color: colors.primary, width: 2)
            : null,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactTile = constraints.maxWidth < 160;
          return Stack(
            fit: StackFit.expand,
            children: [
              // Keep tile gestures below overlay buttons in the Stack so
              // `onDoubleTap` doesn't delay or intercept taps on `_TileButton`.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: onDoubleTap,
                onSecondaryTapUp: openMenu == null
                    ? null
                    : (d) => openMenu(d.globalPosition),
                onLongPress: openMenu == null ? null : () => openMenu(null),
                child: tile.previewHidden
                    ? const _SharingCard()
                    : tile.isScreen && !tile.watching
                    ? _LiveCard(tile: tile, onWatch: onToggleWatch)
                    : tile.track != null
                    ? ValueListenableBuilder<int>(
                        key: videoKey,
                        valueListenable: voiceFullScreenOpen,
                        builder: (context, openFullScreen, _) =>
                            fullScreen || openFullScreen == 0
                            ? videoBuilder?.call(tile.track!, tile.isScreen) ??
                                  lk.VideoTrackRenderer(
                                    tile.track!,
                                    fit: tile.isScreen
                                        ? lk.VideoViewFit.contain
                                        : lk.VideoViewFit.cover,
                                  )
                            : const Center(
                                child: Icon(Icons.fullscreen, size: 32),
                              ),
                      )
                    : Center(
                        child: AccordMemberAvatar(
                          avatarUrl: tile.avatarUrl,
                          initial: initial,
                          radius: 28,
                          backgroundColor: tile.bg,
                          initialStyle: const TextStyle(fontSize: 20),
                        ),
                      ),
              ),
              if (showVolume || showStopWatching)
                Positioned(
                  top: 6,
                  left: 6,
                  right: 6,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showVolume)
                            Builder(
                              builder: (buttonContext) => _TileButton(
                                key: Key('stream-volume-${tile.userId}'),
                                label: 'Volume',
                                icon: Icons.volume_up,
                                onPressed: () {
                                  final box =
                                      buttonContext.findRenderObject()
                                          as RenderBox?;
                                  final anchor = box?.localToGlobal(
                                    box.size.bottomLeft(Offset.zero),
                                  );
                                  openVolume(anchor);
                                },
                              ),
                            ),
                          if (showVolume && showStopWatching)
                            const SizedBox(width: 6),
                          if (showStopWatching)
                            Tooltip(
                              message: 'Stop watching',
                              child: _TileButton(
                                key: Key('stop-watching-${tile.userId}'),
                                label: compactTile ? 'Stop' : 'Stop watching',
                                icon: Icons.visibility_off,
                                onPressed: onToggleWatch,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 6,
                bottom: 6,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (tile.muted) ...[
                          Icon(Icons.mic_off, size: 12, color: colors.red),
                          const SizedBox(width: 4),
                        ],
                        if (tile.isScreen) ...[
                          const Icon(
                            Icons.screen_share,
                            size: 12,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          tile.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A peer's screen share we aren't receiving: their avatar, a LIVE badge and
/// the button that starts the stream.
class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.tile, required this.onWatch});

  final _Tile tile;
  final VoidCallback? onWatch;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final desktop = shouldUseDesktopLayout(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxHeight < 130 || constraints.maxWidth < 150;
        return Center(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!compact) ...[
                    AccordMemberAvatar(
                      avatarUrl: tile.avatarUrl,
                      initial: accordInitial(tile.name),
                      radius: desktop ? 24 : 20,
                      backgroundColor: tile.bg,
                      initialStyle: TextStyle(fontSize: desktop ? 18 : 16),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.red,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'LIVE',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 6 : 10),
                  _TileButton(
                    key: Key('watch-stream-${tile.userId}'),
                    label: compact ? 'Watch' : 'Watch stream',
                    icon: Icons.play_arrow,
                    onPressed: onWatch,
                    primary: true,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A compact pill button drawn over a video tile.
class _TileButton extends StatelessWidget {
  const _TileButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    final isDesktop = shouldUseDesktopLayout(context);
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: primary ? colors.primary : Colors.black54,
        foregroundColor: Colors.white,
        padding: EdgeInsets.symmetric(
          horizontal: isDesktop ? 10 : 12,
          vertical: isDesktop ? 6 : 8,
        ),
        minimumSize: isDesktop ? Size.zero : const Size(44, 40),
        tapTargetSize: isDesktop
            ? MaterialTapTargetSize.shrinkWrap
            : MaterialTapTargetSize.padded,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      icon: Icon(icon, size: 16),
      label: Text(label),
    );
  }
}

/// Stands in for our own screen share on Android/iOS, where previewing the
/// capture would film itself in a feedback loop (see [_Tile.previewHidden]).
class _SharingCard extends StatelessWidget {
  const _SharingCard();

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.screen_share, size: 32, color: colors.green),
              const SizedBox(height: 8),
              Text(
                "You're sharing your screen",
                key: const Key('own-share-card'),
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(color: colors.dirtyWhite),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The in-call control bar at the bottom of the voice view.
class _ControlBar extends ConsumerWidget {
  const _ControlBar({required this.channelId, required this.spaceId});

  final String channelId;
  final String? spaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BonfireThemeExtension.of(context);
    final desktop = shouldUseDesktopLayout(context);
    final voice = ref.watch(voiceControllerProvider);
    final notifier = ref.read(voiceControllerProvider.notifier);
    final serverKey = ref.watchActiveServerKey() ?? '';
    final stage = watchIsStage(ref, spaceId, channelId);
    final myId = ref.watchUserId();
    final me = stage
        ? ref.watch(
            voiceStatesControllerProvider(
              serverKey,
            ).select((cache) => cache[channelId]?[myId]),
          )
        : null;
    final inAudience = stage && (me?.suppress ?? true);
    final moderator = stage
        ? watchVoiceModerationRights(ref, spaceId, channelId: channelId).mute
        : false;
    final canRequestToSpeak = stage
        ? watchCanRequestToSpeak(ref, spaceId, channelId)
        : false;
    final stageAction = stage
        ? stageActionFor(
            me,
            moderator: moderator,
            canRequestToSpeak: canRequestToSpeak,
          )
        : null;
    if (stage) {
      ref.listen(
        voiceStatesControllerProvider(
          serverKey,
        ).select((cache) => cache[channelId]?[myId]?.suppress),
        (prev, next) {
          if (prev == true && next == false) {
            showInfoSnack(context, 'You’re on stage — you can speak now.');
          }
        },
      );
    }
    final pttSettings = voice.selfMute || inAudience
        ? null
        : ref.watch(
            settingsControllerProvider.select(
              (s) => (enabled: s.pushToTalk, keyLabel: s.pushToTalkKeyLabel),
            ),
          );
    final pushToTalk = pttSettings?.enabled ?? false;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: desktop ? 12 : 8,
        vertical: 8,
      ),
      decoration: BoxDecoration(
        color: colors.foreground,
        border: Border(top: BorderSide(color: colors.background, width: 1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pushToTalk)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: SizedBox(
                  width: double.infinity,
                  child: PushToTalkButton(
                    key: const Key('voice-view-push-to-talk-button'),
                    active: voice.pushToTalkActive,
                    keyLabel: pttSettings!.keyLabel,
                    onChanged: notifier.setPushToTalkPressed,
                  ),
                ),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: desktop ? 12 : 6,
            runSpacing: 8,
            children: [
              _ControlButton(
                icon: voice.selfMute || !voice.canSpeak
                    ? Icons.mic_off
                    : Icons.mic,
                tooltip:
                    voice.speakBlockedReason ??
                    (voice.selfMute ? 'Unmute' : 'Mute'),
                active: voice.selfMute || !voice.canSpeak,
                activeColor: colors.red,
                onPressed: notifier.toggleMute,
              ),
              _ControlButton(
                icon: voice.selfDeaf || voice.serverDeaf
                    ? Icons.headset_off
                    : Icons.headset,
                tooltip: voice.serverDeaf
                    ? 'A moderator has deafened you.'
                    : (voice.selfDeaf ? 'Undeafen' : 'Deafen'),
                active: voice.selfDeaf || voice.serverDeaf,
                activeColor: colors.red,
                onPressed: notifier.toggleDeafen,
              ),
              if (stageAction != null && spaceId != null)
                _ControlButton(
                  key: const Key('stage-action'),
                  icon: switch (stageAction) {
                    StageAction.raiseHand => Icons.back_hand_outlined,
                    StageAction.lowerHand => Icons.back_hand,
                    StageAction.speak => Icons.mic_external_on,
                    StageAction.leaveStage => Icons.group,
                  },
                  tooltip: switch (stageAction) {
                    StageAction.raiseHand => 'Raise hand to speak',
                    StageAction.lowerHand => 'Lower hand',
                    StageAction.speak => 'Speak on stage',
                    StageAction.leaveStage => 'Move to audience',
                  },
                  active: stageAction == StageAction.lowerHand,
                  activeColor: colors.primary,
                  onPressed: () {
                    final update = stageUpdateFor(stageAction);
                    updateStage(
                      context,
                      ref,
                      serverKey: serverKey,
                      spaceId: spaceId!,
                      userId: '@me',
                      suppress: update.suppress,
                      requestToSpeak: update.requestToSpeak,
                    );
                  },
                ),
              if (!inAudience)
                _ControlButton(
                  icon: voice.selfVideo ? Icons.videocam_off : Icons.videocam,
                  tooltip: voice.selfVideo ? 'Stop camera' : 'Camera',
                  active: voice.selfVideo,
                  activeColor: colors.green,
                  onPressed: notifier.toggleVideo,
                ),
              if (canShareScreen && !inAudience)
                _ControlButton(
                  icon: voice.selfStream
                      ? Icons.stop_screen_share
                      : Icons.screen_share,
                  tooltip: voice.selfStream ? 'Stop sharing' : 'Screen share',
                  active: voice.selfStream,
                  activeColor: colors.green,
                  onPressed: () => toggleScreenShareWithPicker(context, ref),
                ),
              _ControlButton(
                icon: Icons.settings,
                tooltip: 'Voice settings',
                active: false,
                activeColor: colors.primary,
                onPressed: () => showVoiceSettings(context),
              ),
              _ControlButton(
                icon: Icons.call_end,
                tooltip: 'Disconnect',
                active: true,
                activeColor: colors.red,
                onPressed: () => unawaited(
                  ref
                      .read(callControllerProvider.notifier)
                      .hangUp(channelId, spaceId),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.activeColor,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final Color activeColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = BonfireThemeExtension.of(context);
    return Material(
      color: active ? activeColor : colors.darkGray,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(
          icon,
          size: 20,
          color: active ? Colors.white : colors.dirtyWhite,
        ),
      ),
    );
  }
}

/// The tile spotlighted when nobody picked one: a watched peer's screen share
/// first (what you came to watch), then your own. Unwatched peer streams stay
/// as LIVE cards in the grid.
int _defaultSpotlight(List<_Tile> tiles, String? myId) {
  final theirs = tiles.indexWhere(
    (t) => t.isScreen && t.userId != myId && t.watching,
  );
  return theirs >= 0
      ? theirs
      : tiles.indexWhere((t) => t.isScreen && t.watching);
}
