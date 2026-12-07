import 'dart:async';

import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/authentication/repositories/accord_auth.dart';
import 'package:bonfire/features/channels/controllers/accord_channels.dart';
import 'package:bonfire/features/events/controllers/presence.dart';
import 'package:bonfire/features/notifications/services/sound.dart';
import 'package:bonfire/features/server/controllers/connections.dart';
import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/controllers/voice_states.dart';
import 'package:bonfire/features/voice/services/afk_monitor.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend.dart';
import 'package:bonfire/features/voice/services/mobile_call_bridge.dart';
import 'package:bonfire/features/voice/services/voice_session.dart';
import 'package:bonfire/features/voice/utils/afk_logic.dart';
import 'package:bonfire/features/voice/utils/audio_output_support.dart';
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, EditableText, FocusManager;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:universal_platform/universal_platform.dart';

part 'voice.g.dart';

/// The local user's voice-connection state. Distinct from the per-user
/// [AccordVoiceState] cache ([VoiceStatesController]): this tracks *our* session
/// — which channel we're in, the LiveKit media state, and our self-flags.
@immutable
class VoiceConnection {
  const VoiceConnection({
    this.channelId,
    this.spaceId,
    this.serverKey,
    this.sessionState = VoiceSessionState.disconnected,
    this.selfMute = false,
    this.selfDeaf = false,
    this.selfVideo = false,
    this.selfStream = false,
    this.speakingUserIds = const {},
    this.isAfk = false,
    this.pushToTalkActive = false,
    this.error,
    this.tick = 0,
    this.serverMute = false,
    this.serverDeaf = false,
    this.suppressed = false,
    this.stage = false,
  });

  final String? channelId;
  final String? spaceId;

  /// The connection (`userId@baseUrl`) the voice session is pinned to — *not*
  /// whichever server is active. Every voice REST/gateway call routes through
  /// this key's client so switching servers mid-call doesn't send our
  /// leave/state updates to the wrong server.
  final String? serverKey;
  final VoiceSessionState sessionState;
  final bool selfMute;
  final bool selfDeaf;
  final bool selfVideo;

  /// Whether we're currently screen-sharing.
  final bool selfStream;
  final Set<String> speakingUserIds;

  /// Whether *we* have been idle long enough to count as away (see
  /// `AfkMonitor`); surfaced to other members by flipping our presence to
  /// `idle`.
  final bool isAfk;

  /// Whether push-to-talk is currently transmitting (while the bound key or
  /// hold-to-talk button is held, plus the brief release tail).
  final bool pushToTalkActive;

  /// Transient error message for the voice bar (auto-dismissed by the UI).
  final String? error;

  /// Bumped when the set of renderable LiveKit tracks/participants changes; the
  /// video grid watches it to rebuild its tiles.
  final int tick;

  /// A moderator muted us (the server sends none of our audio).
  final bool serverMute;

  /// A moderator deafened us (the server sends us nothing, takes nothing).
  final bool serverDeaf;

  /// The channel denies us `speak` — or, on a stage, we're in the audience.
  final bool suppressed;

  /// Whether the connected channel is a stage.
  final bool stage;

  bool get isConnected => channelId != null;

  /// Whether we're currently sitting in a stage channel's audience.
  bool get inStageAudience => stage && suppressed;

  /// Whether the server carries our microphone right now.
  bool get canSpeak => !(serverMute || serverDeaf || suppressed);

  /// Why we can't speak (see [canSpeak]), or null.
  String? get speakBlockedReason => voiceSpeakBlockedReason(
    serverMute: serverMute,
    serverDeaf: serverDeaf,
    suppressed: suppressed,
    stage: stage,
  );

  VoiceConnection copyWith({
    String? channelId,
    String? spaceId,
    String? serverKey,
    VoiceSessionState? sessionState,
    bool? selfMute,
    bool? selfDeaf,
    bool? selfVideo,
    bool? selfStream,
    Set<String>? speakingUserIds,
    bool? isAfk,
    bool? pushToTalkActive,
    String? error,
    bool clearError = false,
    int? tick,
    bool? serverMute,
    bool? serverDeaf,
    bool? suppressed,
    bool? stage,
  }) {
    return VoiceConnection(
      channelId: channelId ?? this.channelId,
      spaceId: spaceId ?? this.spaceId,
      serverKey: serverKey ?? this.serverKey,
      sessionState: sessionState ?? this.sessionState,
      selfMute: selfMute ?? this.selfMute,
      selfDeaf: selfDeaf ?? this.selfDeaf,
      selfVideo: selfVideo ?? this.selfVideo,
      selfStream: selfStream ?? this.selfStream,
      speakingUserIds: speakingUserIds ?? this.speakingUserIds,
      isAfk: isAfk ?? this.isAfk,
      pushToTalkActive: pushToTalkActive ?? this.pushToTalkActive,
      error: clearError ? null : (error ?? this.error),
      tick: tick ?? this.tick,
      serverMute: serverMute ?? this.serverMute,
      serverDeaf: serverDeaf ?? this.serverDeaf,
      suppressed: suppressed ?? this.suppressed,
      stage: stage ?? this.stage,
    );
  }
}

/// Orchestrates voice channel join/leave and media toggles (reference:
/// `client_voice.gd`). Owns a single [VoiceSession] (the LiveKit transport) and
/// pushes runtime self-state to the server via `updateVoiceState`.
@Riverpod(keepAlive: true)
class VoiceController extends _$VoiceController {
  VoiceSession? _session;

  /// The LiveKit session, exposed so the video grid can render its tracks.
  VoiceSession? get session => _session;

  /// Installs a stand-in session so tests can exercise the media toggles
  /// (mute/camera/screen share) without a native LiveKit room.
  @visibleForTesting
  set debugSession(VoiceSession? session) => _session = session;

  /// Native Android/iOS background call & screen-capture bridge. Created lazily
  /// so tests that never connect do not touch platform channels.
  MobileCallBridge? _mobileBridge;

  /// Installs a stand-in [MobileCallBridge] so tests can exercise background
  /// call actions (mute/unmute/disconnect) and lifecycle cleanup without
  /// native platform channels.
  @visibleForTesting
  set debugMobileCallBridge(MobileCallBridge? bridge) {
    _mobileBridge?.detach();
    _mobileBridge = bridge;
    if (bridge != null) {
      _wireMobileBridge(bridge);
      bridge.attach();
    }
  }

  MobileCallBridge _ensureMobileBridge() {
    final existing = _mobileBridge;
    if (existing != null) return existing;
    final bridge = MobileCallBridge();
    _wireMobileBridge(bridge);
    return _mobileBridge = bridge;
  }

  void _wireMobileBridge(MobileCallBridge bridge) {
    bridge
      ..onToggleMute = toggleMute
      ..onSetMute = setMute
      ..onDisconnect = _onMobileDisconnect;
  }

  void _onMobileDisconnect() {
    if (!state.isConnected) return;
    unawaited(leave());
  }

  /// The local microphone level (0–1), for the mic-activity meter.
  double get localAudioLevel => _session?.localAudioLevel ?? 0;

  /// Whether the local mic is currently registering as speaking.
  bool get localIsSpeaking => _session?.localIsSpeaking ?? false;

  /// Idle detection for the local user. Created lazily so tests that override
  /// [build] (and so never join) don't install global input hooks.
  AfkMonitor? _afkMonitor;

  AfkMonitor _ensureAfkMonitor() {
    final existing = _afkMonitor;
    if (existing != null) return existing;
    final monitor = AfkMonitor()
      ..onAfkChanged = _onAfkChanged
      ..micActive = _micActive;
    return _afkMonitor = monitor;
  }

  /// The presence status we had before AFK flipped us to `idle`, so returning
  /// restores exactly what the user chose. Null when we didn't touch it.
  String? _presenceBeforeAfk;

  /// The connection key we published the `idle` status on, so it can be undone
  /// even after the voice session (and its `serverKey`) has gone away.
  String? _afkPresenceKey;

  /// Cross-platform system-wide hotkey backend (Windows / macOS / Linux /
  /// no-op). Created lazily so idle sessions and stubbed tests never touch
  /// native keyboard APIs.
  GlobalHotkeyBackend? _hotkeyBackend;
  StreamSubscription<GlobalHotkeyEvent>? _hotkeySub;
  GlobalHotkeyStatus? _lastHotkeyStatus;
  int _hotkeySyncEpoch = 0;
  bool _disposed = false;

  /// Latest global hotkey capability/permission snapshot reported by the
  /// backend, or null before the first probe/sync.
  GlobalHotkeyStatus? get globalHotkeyStatus => _lastHotkeyStatus;

  /// Whether global hotkeys are actively running in the OS backend right now.
  bool get isWatchingGlobalHotkeys => _hotkeyBackend?.isActive ?? false;

  /// Whether Push-to-Talk is actively watched system-wide right now.
  bool get watchesPushToTalkGlobally =>
      _hotkeyBackend?.watchesPushToTalk ?? false;

  /// Whether Mute/Deafen chords are actively watched system-wide right now.
  bool get watchesVoiceChordsGlobally =>
      _hotkeyBackend?.watchesVoiceChords ?? false;

  @override
  VoiceConnection build() {
    _disposed = false;
    // Push live audio device/volume changes to the active session so the voice
    // settings page takes effect without a reconnect.
    ref.listen(
      settingsControllerProvider.select(
        (s) => (
          afkTimeoutMinutes: s.voiceAfkTimeoutMinutes,
          audioInputDeviceId: s.audioInputDeviceId,
          audioOutputDeviceId: s.audioOutputDeviceId,
          outputVolume: s.outputVolume,
          inputVolume: s.inputVolume,
          userVolumes: s.userVolumes,
          locallyMutedUsers: s.locallyMutedUsers,
          pushToTalk: s.pushToTalk,
          pushToTalkKey: s.pushToTalkKey,
          pushToTalkKeyLabel: s.pushToTalkKeyLabel,
          muteHotkey: s.muteHotkey,
          deafenHotkey: s.deafenHotkey,
          audio: voiceAudioOptionsOf(s),
        ),
      ),
      (prev, next) {
        if (prev?.afkTimeoutMinutes != next.afkTimeoutMinutes) {
          _syncAfk();
        }
        if (prev?.pushToTalk != next.pushToTalk) {
          _resetPushToTalk(notifySession: false);
          unawaited(_session?.setPushToTalk(next.pushToTalk));
        } else if (prev?.pushToTalkKey != next.pushToTalkKey &&
            (_pttKeyHeld || _pttGlobalHeld)) {
          _pttKeyHeld = false;
          _pttGlobalHeld = false;
          _syncPushToTalkPressed();
        }
        if (state.isConnected &&
            (prev?.pushToTalk != next.pushToTalk ||
                prev?.pushToTalkKey != next.pushToTalkKey ||
                prev?.pushToTalkKeyLabel != next.pushToTalkKeyLabel ||
                prev?.muteHotkey != next.muteHotkey ||
                prev?.deafenHotkey != next.deafenHotkey)) {
          unawaited(_syncGlobalHotkeys());
        }
        final session = _session;
        if (session == null || !state.isConnected) return;
        if (prev?.audioInputDeviceId != next.audioInputDeviceId) {
          session.setAudioInputDevice(next.audioInputDeviceId);
        }
        if (prev?.audioOutputDeviceId != next.audioOutputDeviceId) {
          session.setAudioOutputDevice(next.audioOutputDeviceId);
        }
        if (prev?.outputVolume != next.outputVolume) {
          session.setOutputVolume(next.outputVolume);
        }
        if (prev?.inputVolume != next.inputVolume) {
          session.setInputVolume(next.inputVolume);
        }
        if (prev?.userVolumes != next.userVolumes ||
            prev?.locallyMutedUsers != next.locallyMutedUsers) {
          session.setUserVolumes(
            _userVolumes(ref.read(settingsControllerProvider)),
          );
        }
        if (prev?.audio != next.audio) {
          session.setAudioOptions(next.audio);
        }
      },
    );
    listenSelf((prev, next) {
      if (prev?.isConnected != next.isConnected) {
        unawaited(_syncGlobalHotkeys());
      }
    });
    final keyHookAttached = _attachKeyHook();
    final lifecycleListener = _attachLifecycleListener();
    ref.onDispose(() {
      _disposed = true;
      _hotkeySyncEpoch++;
      _removedReconnectTimer?.cancel();
      _removedReconnectTimer = null;
      if (keyHookAttached) {
        HardwareKeyboard.instance.removeHandler(_onKeyEvent);
      }
      lifecycleListener?.dispose();
      _releasePushToTalk?.cancel();
      _releasePushToTalk = null;
      _hotkeySub?.cancel();
      _hotkeySub = null;
      final backend = _hotkeyBackend;
      _hotkeyBackend = null;
      if (backend != null) unawaited(backend.dispose());
      _afkMonitor?.dispose();
      _afkMonitor = null;
      final bridge = _mobileBridge;
      _mobileBridge = null;
      if (bridge != null) {
        unawaited(bridge.stopCall());
        unawaited(bridge.releaseScreenCapture());
        bridge.detach();
      }
      _session?.dispose();
      _session = null;
      soundManager.voiceSessionActive = false;
    });
    return const VoiceConnection();
  }

  /// Grace timer after a `participantRemoved` LiveKit disconnect, cancelled
  /// if a gateway move, forced disconnect, or local leave lands first.
  Timer? _removedReconnectTimer;

  /// Our per-participant and per-stream volumes on the server this session is
  /// pinned to.
  Map<String, int> _userVolumes(AccordSettings settings) {
    final key = state.serverKey;
    return key == null ? const {} : settings.userVolumesFor(key);
  }

  /// The client for the connection our voice session is pinned to
  /// ([VoiceConnection.serverKey]), not the active one.
  AccordClient? get _client {
    final key = state.serverKey;
    if (key == null) return null;
    return ref.read(accordAuthProvider.notifier).clientForKey(key);
  }

  /// One-shot guard so a dropped connection triggers at most one proactive
  /// credential-refresh reconnect; reset whenever we (re)connect or leave.
  bool _reconnectAttempted = false;

  /// Serializes every session-mutating operation (join, leave, gateway-driven
  /// reconnect, forced disconnect) so a LiveKit `connect()` and `disconnect()`
  /// never overlap on the one reused [VoiceSession]. Otherwise a channel switch
  /// races the in-flight join against the server's gateway echoes, and the
  /// overlapping connect/teardown cycles wedge the WebRTC layer.
  Future<void> _queue = Future<void>.value();

  Future<void> _serialize(Future<void> Function() op) {
    final next = _queue.then((_) => op());
    // Keep the chain alive even if one op throws; the caller still sees the
    // error via [next].
    _queue = next.catchError((_) {});
    return next;
  }

  /// Joins the voice [channelId] in [spaceId]. Leaves any current channel
  /// first, fetches LiveKit credentials over REST, then connects the session.
  /// [spaceId] is null for DM/group-DM calls, which have no parent space.
  Future<void> join(String channelId, String? spaceId) async {
    // Joining is itself activity — never land in a channel already AFK.
    _ensureAfkMonitor().markActivity();
    await _serialize(() => _joinLocked(channelId, spaceId));
    _syncAfk();
  }

  Future<void> _joinLocked(String channelId, String? spaceId) async {
    if (state.channelId == channelId && !needsReconnect(state.sessionState)) {
      return;
    }
    if (state.isConnected) await _leaveLocked();

    // Pin to whichever connection is active *now* — the server whose channel
    // was tapped.
    final serverKey = ref.read(connectionsControllerProvider).activeKey;
    final client = serverKey == null
        ? null
        : ref.read(accordAuthProvider.notifier).clientForKey(serverKey);
    if (client == null) {
      state = state.copyWith(error: 'No connection found');
      return;
    }

    _session ??= _buildSession();
    _removedReconnectTimer?.cancel();
    _removedReconnectTimer = null;
    _reconnectAttempted = false;

    final result = await client.voice.join(
      channelId,
      selfMute: state.selfMute,
      selfDeaf: state.selfDeaf,
    );
    final info = result.data;
    if (!result.ok || info is! AccordVoiceServerUpdate) {
      state = state.copyWith(
        error: voiceJoinErrorMessage(result.error?.message),
      );
      return;
    }
    final url = info.livekitUrl;
    final token = info.token;
    if (url == null || url.isEmpty || token == null || token.isEmpty) {
      await client.voice.leave(channelId);
      state = state.copyWith(
        error: 'Voice backend unavailable — server returned no credentials',
      );
      return;
    }

    state = state.copyWith(
      channelId: channelId,
      spaceId: spaceId,
      serverKey: serverKey,
      sessionState: VoiceSessionState.connecting,
      clearError: true,
      serverMute: info.voiceState?.mute ?? false,
      serverDeaf: info.voiceState?.deaf ?? false,
      suppressed: info.voiceState?.suppress ?? false,
      stage: _isStage(serverKey, spaceId, channelId),
    );
    final settings = ref.read(settingsControllerProvider);
    _resetPushToTalk(notifySession: false);
    await _session!.setPushToTalk(settings.pushToTalk);
    // Flag the live call *before* the media session comes up, so no chime can
    // reconfigure the platform audio session underneath it.
    soundManager.voiceSessionActive = true;
    await _session!.connect(
      url,
      token,
      selfMute: state.selfMute || !state.canSpeak,
      selfDeaf: state.selfDeaf,
      relayOnly: settings.voiceRelayOnly,
      audioInputDeviceId: settings.audioInputDeviceId,
      audioOutputDeviceId: settings.audioOutputDeviceId,
      outputVolume: settings.outputVolume,
      inputVolume: settings.inputVolume,
      userVolumes: _userVolumes(settings),
      audio: voiceAudioOptionsOf(settings),
    );
    _applyConnectOutcome();
    if (state.sessionState == VoiceSessionState.failed) return;
    final bridge = _ensureMobileBridge();
    unawaited(
      bridge.startCall(
        channelName: _resolveCallLabel(channelId, spaceId, serverKey),
        muted: state.selfMute,
      ),
    );
    soundManager.play('voice_join');
    await _refreshVoiceStates(channelId);
  }

  String _resolveCallLabel(
    String channelId,
    String? spaceId,
    String? serverKey,
  ) {
    if (spaceId != null && serverKey != null) {
      final provider = accordChannelsControllerProvider(serverKey, spaceId);
      final channels = ref.exists(provider) ? ref.read(provider) : null;
      final name = channels
          ?.firstWhereOrNull((c) => c.id == channelId)
          ?.name
          ?.trim();
      if (name != null && name.isNotEmpty) return name;
      return 'Voice channel';
    }
    return 'Voice call';
  }

  /// After a (re)connect: report a failed media connection. If only microphone
  /// capture or publishing failed, we stay in the channel so you can listen,
  /// mark the mic as muted, tell the server, and surface the reason in the bar
  /// rather than showing a live mic that sends nothing (#325).
  void _applyConnectOutcome() {
    final connectionError = _session?.lastError;
    if (connectionError != null && state.isConnected) {
      soundManager.voiceSessionActive = false;
      unawaited(_mobileBridge?.stopCall());
      state = state.copyWith(
        sessionState: VoiceSessionState.failed,
        error: connectionError,
      );
      return;
    }
    final micError = _session?.micError;
    if (micError == null || !state.isConnected || state.selfMute) return;
    state = state.copyWith(selfMute: true, error: micError);
    unawaited(_mobileBridge?.updateCall(muted: true));
    _sendVoiceStateUpdate();
  }

  /// Leaves the current voice channel and tears the session down.
  Future<void> leave() async {
    await _serialize(_leaveLocked);
    _syncAfk();
  }

  Future<void> _leaveLocked() async {
    final channelId = state.channelId;
    if (channelId == null) return;
    _removedReconnectTimer?.cancel();
    _removedReconnectTimer = null;
    _reconnectAttempted = false;
    _resetPushToTalk(notifySession: false);
    await _session?.disconnect();
    unawaited(_mobileBridge?.stopCall());
    soundManager.voiceSessionActive = false;
    await _client?.voice.leave(channelId);
    soundManager.play('voice_leave');
    state = const VoiceConnection();
  }

  void toggleMute() => setMute(!state.selfMute);

  void setMute(bool muted) {
    _afkMonitor?.markActivity();
    // Outside a call the preference is kept for the next join.
    if (!state.isConnected) {
      state = state.copyWith(selfMute: muted);
      soundManager.play(muted ? 'mute' : 'unmute');
      return;
    }
    if (muted) _resetPushToTalk(notifySession: true);
    state = state.copyWith(selfMute: muted);
    soundManager.play(muted ? 'mute' : 'unmute');
    unawaited(_mobileBridge?.updateCall(muted: muted));
    _sendVoiceStateUpdate();
    // Our own unmute still counts, but the mic stays off until the server
    // lets us speak again (see [applyServerFlags]).
    if (!muted && !state.canSpeak) {
      state = state.copyWith(error: state.speakBlockedReason);
      return;
    }
    final session = _session;
    if (session != null) unawaited(_applyMic(session, enabled: !muted));
  }

  /// Our own voice state changed on the server: a moderator muted or deafened
  /// us (or lifted it), or the channel's `speak` right changed. LiveKit already
  /// enforces it; this keeps the bar and the microphone in step.
  void applyServerFlags(AccordVoiceState vs) {
    if (!state.isConnected || vs.channelId != state.channelId) return;
    final couldSpeak = state.canSpeak;
    final previousReason = state.speakBlockedReason;
    state = state.copyWith(
      serverMute: vs.mute,
      serverDeaf: vs.deaf,
      suppressed: vs.suppress,
    );
    if (state.canSpeak &&
        previousReason != null &&
        state.error == previousReason) {
      state = state.copyWith(clearError: true);
    }
    final session = _session;
    if (session == null || couldSpeak == state.canSpeak) return;
    if (!state.canSpeak) {
      final clearStageMedia =
          state.inStageAudience && (state.selfVideo || state.selfStream);
      state = state.copyWith(
        error: state.speakBlockedReason,
        selfVideo: clearStageMedia ? false : null,
        selfStream: clearStageMedia ? false : null,
      );
      unawaited(session.setMicEnabled(false));
      if (clearStageMedia) {
        unawaited(session.setCameraEnabled(false));
        unawaited(session.setScreenShareEnabled(false));
      }
    } else if (!state.selfMute) {
      unawaited(_applyMic(session, enabled: true));
    }
  }

  /// Applies a mute toggle to the media session. An *unmute* that fails (the
  /// OS denied the mic, no capture device) is reverted so the bar doesn't show
  /// a live mic that isn't, and the reason is surfaced.
  Future<void> _applyMic(VoiceSession session, {required bool enabled}) async {
    final error = await session.setMicEnabled(enabled);
    if (!identical(session, _session) ||
        !enabled ||
        !state.isConnected ||
        state.selfMute) {
      return;
    }
    if (error == null) {
      if (state.error?.startsWith('Microphone ') ?? false) {
        state = state.copyWith(clearError: true);
      }
      return;
    }
    state = state.copyWith(selfMute: true, error: error);
    unawaited(_mobileBridge?.updateCall(muted: true));
    _sendVoiceStateUpdate();
  }

  void toggleDeafen() => setDeafen(!state.selfDeaf);

  void setDeafen(bool deafened) {
    _afkMonitor?.markActivity();
    if (!state.isConnected) {
      state = state.copyWith(selfDeaf: deafened);
      soundManager.play(deafened ? 'deafen' : 'undeafen');
      return;
    }
    _session?.setDeafened(deafened);
    state = state.copyWith(selfDeaf: deafened);
    soundManager.play(deafened ? 'deafen' : 'undeafen');
    _sendVoiceStateUpdate();
  }

  Future<void> toggleVideo() async {
    if (!state.isConnected) return;
    final enable = !state.selfVideo;
    if (enable && state.inStageAudience) {
      state = state.copyWith(error: stageAudienceReason);
      return;
    }
    if (enable) {
      final settings = ref.read(settingsControllerProvider);
      final (width, height) = settings.videoDimensions;
      await _session?.setCameraEnabled(
        true,
        width: width,
        height: height,
        fps: settings.videoFps,
        bitrate: settings.videoBitrate,
        deviceId: settings.videoInputDeviceId,
      );
    } else {
      await _session?.setCameraEnabled(false);
    }
    state = state.copyWith(selfVideo: enable);
    _sendVoiceStateUpdate();
  }

  /// Toggles screen sharing. When starting, [sourceId] selects a specific
  /// screen/window chosen from the desktop source picker (null = let the
  /// platform prompt). Quality comes from the *screen-share* settings, not the
  /// camera ones.
  Future<void> toggleScreenShare({String? sourceId}) async {
    if (!state.isConnected) return;
    final enable = !state.selfStream;
    if (enable && state.inStageAudience) {
      state = state.copyWith(error: stageAudienceReason);
      return;
    }
    if (enable) {
      final settings = ref.read(settingsControllerProvider);
      final (width, height) = settings.screenShareDimensions;
      // A cancelled picker or a failed capture leaves nothing shared: the
      // state must not say otherwise (the bar showed a "sharing" button and
      // a phantom tile after dismissing the browser prompt).
      final started = await _session?.setScreenShareEnabled(
        true,
        sourceId: sourceId,
        width: width,
        height: height,
        fps: settings.screenShareFps,
        bitrate: settings.screenShareBitrate,
        motionPriority: settings.screenShareMotionPriority,
        withAudio: canShareScreenAudio && settings.screenShareAudio,
      );
      if (started != true) return;
    } else {
      await _session?.setScreenShareEnabled(false);
    }
    state = state.copyWith(selfStream: enable);
    soundManager.play(enable ? 'stream_start' : 'stream_stop');
    _sendVoiceStateUpdate();
  }

  /// Whether we are receiving [userId]'s screen share.
  bool isWatchingStream(String userId) =>
      _session?.isWatchingStream(userId) ?? false;

  /// Starts or stops receiving [userId]'s screen share.
  Future<void> setWatchingStream(String userId, bool watch) async {
    await _session?.setWatchingStream(userId, watch);
  }

  /// A peer in our channel went live or ended their stream.
  void _onRemoteStreamChanged(String userId, {required bool started}) {
    soundManager.play(started ? 'stream_start' : 'stream_stop');
  }

  /// Fresh LiveKit credentials arrived over the gateway. Reconnects only when
  /// the session has actually dropped ([needsReconnect]); serialized behind any
  /// in-flight join. When [info.moved] is true, follows a moderator move into
  /// the new channel without leaving voice first.
  void handleServerUpdate(AccordVoiceServerUpdate info, {String? serverKey}) {
    if (info.moved) {
      if (serverKey != null && serverKey != state.serverKey) return;
      _serialize(() => _followMoveLocked(info));
      return;
    }
    _serialize(() => _serverUpdateLocked(info));
  }

  /// A moderator moved us to another channel: reconnect to the new room with
  /// the credentials the server sent, without leaving voice on the server
  /// (it already moved us there).
  Future<void> _followMoveLocked(AccordVoiceServerUpdate info) async {
    if (!state.isConnected || info.channelId.isEmpty) return;
    if (!isMoveForUs(
      currentChannelId: state.channelId,
      fromChannelId: info.fromChannelId,
      toChannelId: info.channelId,
    )) {
      return;
    }
    final url = info.livekitUrl;
    final token = info.token;
    if (url == null || url.isEmpty || token == null || token.isEmpty) return;
    _removedReconnectTimer?.cancel();
    _removedReconnectTimer = null;
    final flags = info.voiceState;
    state = state.copyWith(
      channelId: info.channelId,
      spaceId: info.spaceId.isEmpty ? null : info.spaceId,
      sessionState: VoiceSessionState.connecting,
      // Camera and screen share don't follow us into the new room.
      selfVideo: false,
      selfStream: false,
      serverMute: flags?.mute ?? state.serverMute,
      serverDeaf: flags?.deaf ?? state.serverDeaf,
      suppressed: flags?.suppress ?? false,
      stage: _isStage(
        state.serverKey,
        info.spaceId.isEmpty ? null : info.spaceId,
        info.channelId,
      ),
      clearError: true,
    );
    _reconnectAttempted = false;
    final settings = ref.read(settingsControllerProvider);
    await _session?.connect(
      url,
      token,
      selfMute: state.selfMute || !state.canSpeak,
      selfDeaf: state.selfDeaf,
      relayOnly: settings.voiceRelayOnly,
      audioInputDeviceId: settings.audioInputDeviceId,
      audioOutputDeviceId: settings.audioOutputDeviceId,
      outputVolume: settings.outputVolume,
      inputVolume: settings.inputVolume,
      userVolumes: _userVolumes(settings),
      audio: voiceAudioOptionsOf(settings),
    );
    _applyConnectOutcome();
    if (state.sessionState == VoiceSessionState.failed) return;
    soundManager.play('voice_join');
    await _refreshVoiceStates(info.channelId);
  }

  Future<void> _serverUpdateLocked(AccordVoiceServerUpdate info) async {
    if (!state.isConnected || state.channelId != info.channelId) return;
    final url = info.livekitUrl;
    final token = info.token;
    if (url == null || url.isEmpty || token == null || token.isEmpty) return;
    final sessionState = _session?.state;
    if (sessionState == null || !needsReconnect(sessionState)) return;
    final settings = ref.read(settingsControllerProvider);
    await _session?.connect(
      url,
      token,
      selfMute: state.selfMute || !state.canSpeak,
      selfDeaf: state.selfDeaf,
      relayOnly: settings.voiceRelayOnly,
      audioInputDeviceId: settings.audioInputDeviceId,
      audioOutputDeviceId: settings.audioOutputDeviceId,
      outputVolume: settings.outputVolume,
      inputVolume: settings.inputVolume,
      userVolumes: _userVolumes(settings),
      audio: voiceAudioOptionsOf(settings),
    );
    _applyConnectOutcome();
    if (state.sessionState == VoiceSessionState.failed) return;
    await _refreshVoiceStates(info.channelId);
  }

  /// The server removed us from voice (our gateway state's channel went null).
  /// [leftChannel] is the channel the null-echo reported leaving; the teardown
  /// only fires if we're *still* in it when this runs, since a channel switch's
  /// own echo queues behind the join to the new channel.
  void handleForcedDisconnect(String? leftChannel) {
    _serialize(() => _forcedDisconnectLocked(leftChannel));
  }

  Future<void> _forcedDisconnectLocked(String? leftChannel) async {
    if (!state.isConnected) return;
    if (leftChannel != null && state.channelId != leftChannel) return;
    _removedReconnectTimer?.cancel();
    _removedReconnectTimer = null;
    _reconnectAttempted = false;
    _resetPushToTalk(notifySession: false);
    await _session?.disconnect();
    unawaited(_mobileBridge?.stopCall());
    soundManager.voiceSessionActive = false;
    state = const VoiceConnection();
    _syncAfk();
  }

  bool _isStage(String? serverKey, String? spaceId, String? channelId) {
    if (serverKey == null || spaceId == null || channelId == null) return false;
    return ref
            .read(accordChannelsControllerProvider(serverKey, spaceId))
            ?.firstWhereOrNull((c) => c.id == channelId)
            ?.type ==
        'stage';
  }

  VoiceSession _buildSession() => VoiceSession(
    mobileBridge: _ensureMobileBridge(),
  )
    ..onChanged = _onSessionChanged
    ..onTracksChanged = _onSessionTracksChanged
    ..onRemoteStreamChanged = _onRemoteStreamChanged
    ..onStateChanged = _onSessionStateChanged
    ..onDisconnected = _onSessionDisconnected
    ..onScreenShareChanged = _onSessionScreenShareChanged
    ..setPushToTalk(ref.read(settingsControllerProvider).pushToTalk);

  void _onSessionScreenShareChanged(bool active) {
    if (!state.isConnected || state.selfStream == active) return;
    state = state.copyWith(selfStream: active);
    _sendVoiceStateUpdate();
  }

  // ── Global & focus-only voice hotkeys (PTT, Mute, Deafen) ─────────────────

  bool get _isMacOS => !kIsWeb && UniversalPlatform.isMacOS;

  GlobalHotkeyBackend _ensureHotkeyBackend() {
    final existing = _hotkeyBackend;
    if (existing != null) return existing;
    final backend = createGlobalHotkeyBackend();
    _hotkeyBackend = backend;
    _hotkeySub = backend.events.listen(_onGlobalHotkeyEvent);
    return backend;
  }

  /// Re-checks OS hotkey permissions/portal availability and, if currently in a
  /// voice call, activates or refreshes the global watcher immediately.
  Future<GlobalHotkeyStatus> refreshGlobalHotkeyStatus() async {
    final backend = _ensureHotkeyBackend();
    if (state.isConnected) {
      await _syncGlobalHotkeys();
      return _lastHotkeyStatus ?? await backend.checkStatus();
    }
    final status = await backend.checkStatus();
    _lastHotkeyStatus = status;
    return status;
  }

  Future<void> _syncGlobalHotkeys() async {
    final epoch = ++_hotkeySyncEpoch;
    if (_disposed || !state.isConnected) {
      _releasePushToTalk?.cancel();
      _releasePushToTalk = null;
      _pttGlobalHeld = false;
      await _hotkeyBackend?.stop();
      return;
    }

    final settings = ref.read(settingsControllerProvider);
    final config = GlobalHotkeyConfig(
      pushToTalkUsage: settings.pushToTalk ? settings.pushToTalkKey : null,
      pushToTalkLabel: settings.pushToTalk ? settings.pushToTalkKeyLabel : null,
      toggleMute: settings.effectiveMuteHotkey(macOS: _isMacOS),
      toggleDeafen: settings.effectiveDeafenHotkey(macOS: _isMacOS),
    );

    final backend = _ensureHotkeyBackend();
    if (config.isEmpty) {
      await backend.stop();
      return;
    }

    final status = await backend.start(config);
    if (_disposed || epoch != _hotkeySyncEpoch || !state.isConnected) {
      await backend.stop();
      return;
    }
    _lastHotkeyStatus = status;
  }

  void _onGlobalHotkeyEvent(GlobalHotkeyEvent event) {
    if (_disposed || !state.isConnected) return;
    switch (event.action) {
      case GlobalVoiceAction.pushToTalk:
        _pttGlobalHeld = event.pressed;
        _syncPushToTalkPressed();
      case GlobalVoiceAction.toggleMute:
        if (event.pressed) toggleMute();
      case GlobalVoiceAction.toggleDeafen:
        if (event.pressed) toggleDeafen();
    }
  }

  /// Pending close of the push-to-talk mic after release.
  Timer? _releasePushToTalk;

  bool _pttKeyHeld = false;
  bool _pttGlobalHeld = false;
  bool _pttButtonHeld = false;

  /// Hooks [_onKeyEvent] into the app-wide keyboard. Returns false where no
  /// services binding exists (pure-Dart tests), which have no keyboard anyway.
  bool _attachKeyHook() {
    try {
      HardwareKeyboard.instance.addHandler(_onKeyEvent);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Releases a held in-app keyboard push-to-talk key if the app loses focus,
  /// since the OS may swallow the matching key-up event while unfocused.
  AppLifecycleListener? _attachLifecycleListener() {
    try {
      return AppLifecycleListener(
        onStateChange: (lifecycleState) {
          if (lifecycleState != AppLifecycleState.resumed &&
              _pttKeyHeld &&
              !watchesPushToTalkGlobally) {
            _pttKeyHeld = false;
            _syncPushToTalkPressed();
          }
        },
      );
    } on FlutterError {
      return null;
    }
  }

  bool _isTextInputFocused() {
    try {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return false;
      return context.widget is EditableText ||
          context.findAncestorWidgetOfExactType<EditableText>() != null;
    } on FlutterError {
      return false;
    }
  }

  bool _isFunctionHidKey(int usage) {
    const page = 0x00070000;
    final code = usage - page;
    return (code >= 0x3A && code <= 0x45) || (code >= 0x68 && code <= 0x73);
  }

  /// Focus-only fallback for Push-to-Talk, Mute, and Deafen. Each category
  /// stands down automatically whenever the OS [GlobalHotkeyBackend] is
  /// actively handling it system-wide, avoiding double toggles while focused.
  bool _onKeyEvent(KeyEvent event) {
    if (event is KeyRepeatEvent || !state.isConnected) return false;
    final settings = ref.read(settingsControllerProvider);
    final usage = event.physicalKey.usbHidUsage;

    // Push-to-Talk (never consumes the event, so the key still behaves normally
    // in text fields; non-modifier keys are suppressed while typing).
    if (settings.pushToTalk &&
        !watchesPushToTalkGlobally &&
        usage == settings.pushToTalkKey) {
      if (event is KeyDownEvent) {
        if (!shouldTriggerPushToTalkKeyDown(
          usbHidUsage: usage,
          textInputFocused: _isTextInputFocused(),
        )) {
          return false;
        }
        if (!_pttKeyHeld) {
          _pttKeyHeld = true;
          _syncPushToTalkPressed();
        }
      } else if (event is KeyUpEvent) {
        if (_pttKeyHeld) {
          _pttKeyHeld = false;
          _syncPushToTalkPressed();
        }
      }
      return false;
    }

    // Mute / Deafen chords (focus-only fallback when global chord watcher is
    // inactive, unavailable, or awaiting OS permission).
    if (event is KeyDownEvent && !watchesVoiceChordsGlobally) {
      final muteChord = settings.effectiveMuteHotkey(macOS: _isMacOS);
      final deafenChord = settings.effectiveDeafenHotkey(macOS: _isMacOS);
      final keyboard = HardwareKeyboard.instance;
      final control = keyboard.isControlPressed;
      final shift = keyboard.isShiftPressed;
      final alt = keyboard.isAltPressed;
      final meta = keyboard.isMetaPressed;

      bool matchesChord(GlobalHotkeyChord? chord) {
        if (chord == null || chord.isUnbound || chord.usbHidUsage != usage) {
          return false;
        }
        if (!chord.matchesModifiers(
          control: control,
          shift: shift,
          alt: alt,
          meta: meta,
        )) {
          return false;
        }
        if (!chord.hasModifiers &&
            !_isFunctionHidKey(usage) &&
            _isTextInputFocused()) {
          return false;
        }
        return true;
      }

      if (matchesChord(muteChord)) {
        toggleMute();
        return true;
      }
      if (matchesChord(deafenChord)) {
        toggleDeafen();
        return true;
      }
    }

    return false;
  }

  /// Hold-to-talk button pressed or released. Releasing keeps the mic open for
  /// [pushToTalkReleaseDelay] so the last word isn't clipped.
  void setPushToTalkPressed(bool pressed) {
    _pttButtonHeld = pressed;
    _syncPushToTalkPressed();
  }

  void _syncPushToTalkPressed() {
    final session = _session;
    final enabled = ref.read(settingsControllerProvider).pushToTalk;
    if (!state.isConnected || state.selfMute || !enabled) {
      _resetPushToTalk(notifySession: session != null);
      return;
    }
    final held = _pttKeyHeld || _pttGlobalHeld || _pttButtonHeld;
    if (held) {
      _releasePushToTalk?.cancel();
      _releasePushToTalk = null;
      _afkMonitor?.markActivity();
      if (!state.pushToTalkActive) {
        state = state.copyWith(pushToTalkActive: true);
      }
      if (session != null) {
        unawaited(session.setPushToTalkPressed(true));
      }
    } else {
      if (!state.pushToTalkActive && _releasePushToTalk == null) return;
      _releasePushToTalk?.cancel();
      _releasePushToTalk = Timer(pushToTalkReleaseDelay, () {
        _releasePushToTalk = null;
        if (!state.isConnected) return;
        if (state.pushToTalkActive) {
          state = state.copyWith(pushToTalkActive: false);
        }
        final current = _session;
        if (current != null) {
          unawaited(current.setPushToTalkPressed(false));
        }
      });
    }
  }

  void _resetPushToTalk({required bool notifySession}) {
    _releasePushToTalk?.cancel();
    _releasePushToTalk = null;
    _pttKeyHeld = false;
    _pttGlobalHeld = false;
    _pttButtonHeld = false;
    if (state.pushToTalkActive) {
      state = state.copyWith(pushToTalkActive: false);
    }
    if (notifySession) {
      final session = _session;
      if (session != null) {
        unawaited(session.setPushToTalkPressed(false));
      }
    }
  }

  /// High-frequency speaker churn (many times per second while anyone talks):
  /// only push a new state when the speaking set actually changed.
  void _onSessionChanged() {
    final speaking = _session?.speakingUserIds ?? const {};
    if (setEquals(speaking, state.speakingUserIds)) return;
    state = state.copyWith(speakingUserIds: speaking);
  }

  void _onSessionTracksChanged() {
    state = state.copyWith(tick: state.tick + 1);
  }

  /// Dismisses the transient voice error.
  void clearError() {
    if (state.error == null) return;
    state = state.copyWith(clearError: true);
  }

  void _onSessionStateChanged(VoiceSessionState sessionState) {
    if (!state.isConnected) return;
    // A clean (re)connection re-arms the one-shot reconnect guard.
    if (sessionState == VoiceSessionState.connected) {
      _reconnectAttempted = false;
    }
    state = state.copyWith(sessionState: sessionState);
  }

  void _onSessionDisconnected({
    required bool intentional,
    bool removed = false,
  }) {
    if (!shouldAutoReconnect(
      intentional: intentional,
      stillConnected: state.isConnected,
      alreadyAttempted: _reconnectAttempted,
    )) {
      return;
    }
    if (removed) {
      // The server pulled us out of the room: a move or a disconnect is on its
      // way over the gateway. Give it a moment before falling back to a
      // reconnect, which would otherwise put us back where we were.
      final channelBefore = state.channelId;
      state = state.copyWith(sessionState: VoiceSessionState.reconnecting);
      _removedReconnectTimer?.cancel();
      _removedReconnectTimer = Timer(removedReconnectGrace, () {
        _removedReconnectTimer = null;
        if (!ref.mounted ||
            !state.isConnected ||
            state.channelId != channelBefore) {
          return;
        }
        _serialize(_reconnectLocked);
      });
      return;
    }
    // LiveKit gave up its own retries. Rather than wait on a gateway push that
    // may never come, refresh credentials and reconnect; a concurrent
    // voice.server_update is safe because both paths share [_queue].
    state = state.copyWith(sessionState: VoiceSessionState.reconnecting);
    _serialize(_reconnectLocked);
  }

  /// Re-fetches LiveKit credentials over REST for the channel we're still in and
  /// reconnects the session. One attempt per drop (guarded by
  /// [_reconnectAttempted], re-armed on a successful connect).
  Future<void> _reconnectLocked() async {
    if (_reconnectAttempted || !state.isConnected) return;
    // A gateway server_update may have already reconnected us while this was
    // queued; don't tear a healthy session back down.
    if (_session?.state == VoiceSessionState.connected) return;
    final channelId = state.channelId!;
    final client = _client;
    if (client == null) return;
    _reconnectAttempted = true;

    final result = await client.voice.join(
      channelId,
      selfMute: state.selfMute,
      selfDeaf: state.selfDeaf,
    );
    final info = result.data;
    if (!result.ok || info is! AccordVoiceServerUpdate) {
      state = state.copyWith(
        sessionState: VoiceSessionState.failed,
        error: 'Voice reconnect failed — could not refresh credentials',
      );
      return;
    }
    final url = info.livekitUrl;
    final token = info.token;
    if (url == null || url.isEmpty || token == null || token.isEmpty) {
      state = state.copyWith(
        sessionState: VoiceSessionState.failed,
        error: 'Voice reconnect failed',
      );
      return;
    }
    final flags = info.voiceState;
    if (flags != null) {
      state = state.copyWith(
        serverMute: flags.mute,
        serverDeaf: flags.deaf,
        suppressed: flags.suppress,
      );
    }
    final settings = ref.read(settingsControllerProvider);
    await _session?.connect(
      url,
      token,
      selfMute: state.selfMute || !state.canSpeak,
      selfDeaf: state.selfDeaf,
      relayOnly: settings.voiceRelayOnly,
      audioInputDeviceId: settings.audioInputDeviceId,
      audioOutputDeviceId: settings.audioOutputDeviceId,
      outputVolume: settings.outputVolume,
      inputVolume: settings.inputVolume,
      userVolumes: _userVolumes(settings),
      audio: voiceAudioOptionsOf(settings),
    );
    _applyConnectOutcome();
    if (state.sessionState == VoiceSessionState.failed) return;
    await _refreshVoiceStates(channelId);
  }

  Future<void> _refreshVoiceStates(String channelId) async {
    final client = _client;
    final serverKey = state.serverKey;
    if (client == null || serverKey == null) return;
    final result = await client.voice.getStatus(channelId);
    final data = result.data;
    if (_client != client ||
        state.serverKey != serverKey ||
        !result.ok ||
        data is! List<AccordVoiceState>) {
      return;
    }
    ref
        .read(voiceStatesControllerProvider(serverKey).notifier)
        .seedChannel(channelId, data);
  }

  // ── AFK ──
  //
  // Detection is client-side: `AccordVoiceState` has no `afk` field and
  // `updateVoiceState` accepts only the self_* flags, so AFK is published to
  // other members by flipping our presence to `idle`.

  /// Re-points the idle monitor at the current connection + timeout setting.
  void _syncAfk() {
    final minutes = ref.read(settingsControllerProvider).voiceAfkTimeoutMinutes;
    _ensureAfkMonitor().update(
      connected: state.isConnected,
      timeout: effectiveAfkTimeout(minutes),
    );
  }

  /// Whether the mic is picking us up right now — talking counts as activity
  /// even with no keyboard/mouse input. Muted means no input by definition.
  bool _micActive() {
    final session = _session;
    if (session == null || state.selfMute || !state.canSpeak) return false;
    final settings = ref.read(settingsControllerProvider);
    if (settings.pushToTalk && !state.pushToTalkActive) return false;
    if (session.localIsSpeaking) return true;
    return session.localAudioLevel >= settings.speakingThreshold;
  }

  void _onAfkChanged(bool afk) {
    if (state.isAfk == afk) return;
    state = state.copyWith(isAfk: afk);
    _publishAfkPresence(afk);
    if (afk) unawaited(_moveToAfkChannel());
  }

  /// Mirrors AFK onto our presence so *other* members can see it. Only ever
  /// touches a plain `online` status: a user who deliberately picked DND or
  /// Invisible keeps it, and we restore whatever they had on return.
  void _publishAfkPresence(bool afk) {
    // On the way back, use the connection we *published on* rather than the
    // current one: leaving voice clears `serverKey` before the AFK flag is
    // cleared, and a stranded `idle` status would never be restored.
    final key = afk ? state.serverKey : _afkPresenceKey;
    if (key == null) return;
    final client = ref.read(accordAuthProvider.notifier).clientForKey(key);
    final userId = ref
        .read(connectionsControllerProvider)
        .connectionFor(key)
        ?.session
        .userId;
    if (client == null || userId == null) return;
    final presences = ref.read(presenceControllerProvider(key));
    final current = accordPresenceStatus(presences, userId);

    if (afk) {
      if (current != 'online') return;
      _presenceBeforeAfk = current;
      _afkPresenceKey = key;
      _setPresence(client, key, userId, 'idle', presences);
    } else {
      final restore = _presenceBeforeAfk;
      _presenceBeforeAfk = null;
      _afkPresenceKey = null;
      // Don't stomp a status the user changed by hand while away.
      if (restore == null || current != 'idle') return;
      _setPresence(client, key, userId, restore, presences);
    }
  }

  void _setPresence(
    AccordClient client,
    String serverKey,
    String userId,
    String status,
    PresenceMap presences,
  ) {
    final custom = accordCustomStatus(presences, userId);
    client.gateway.updatePresence(
      status,
      activity: custom == null ? const {} : {'name': custom, 'type': 'custom'},
    );
    ref
        .read(presenceControllerProvider(serverKey).notifier)
        .upsert(
          AccordPresence(
            userId: userId,
            status: status,
            activities: custom == null
                ? []
                : [AccordActivity(name: custom, type: 'custom')],
          ),
        );
  }

  /// Moves us into the space's designated AFK channel, when it has one. Accord
  /// has no server-side move, so this is a plain re-join of the local user.
  Future<void> _moveToAfkChannel() async {
    if (!ref.read(settingsControllerProvider).voiceAfkAutoMove) return;
    final spaceId = state.spaceId;
    final serverKey = state.serverKey;
    if (spaceId == null || serverKey == null) return;
    // `_joinLocked` pins to whichever connection is *active*, so only auto-move
    // when the call is on that connection — otherwise we'd rejoin on the wrong
    // server.
    final connections = ref.read(connectionsControllerProvider);
    if (connections.activeKey != serverKey) return;
    final space = connections
        .connectionFor(serverKey)
        ?.spaces
        .firstWhereOrNull((s) => s.id == spaceId);
    final afkChannelId = space?.afkChannelId;
    if (afkChannelId == null ||
        afkChannelId.isEmpty ||
        afkChannelId == state.channelId) {
      return;
    }

    // Deliberately the private join: the public one marks activity and
    // re-syncs, which would immediately un-AFK us again.
    await _serialize(() => _joinLocked(afkChannelId, spaceId));
    if (state.isConnected && (_afkMonitor?.isAfk ?? false)) {
      state = state.copyWith(isAfk: true);
    }
  }

  void _sendVoiceStateUpdate() {
    final channelId = state.channelId;
    if (channelId == null) return;
    // `spaceId` is null during a DM call; the server resolves the scope from
    // the channel.
    _client?.updateVoiceState(
      state.spaceId,
      channelId,
      selfMute: state.selfMute,
      selfDeaf: state.selfDeaf,
      selfVideo: state.selfVideo,
      selfStream: state.selfStream,
    );
  }
}
