import 'dart:async';
import 'dart:math' as math;

import 'package:bonfire/features/voice/services/mobile_call_bridge.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:bonfire/features/voice/utils/voice_stats.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

/// Lifecycle of the LiveKit media connection, mirroring the reference client's
/// `ClientModels.VoiceSessionState`.
enum VoiceSessionState {
  connecting,
  connected,
  reconnecting,
  failed,
  disconnected,
}

/// Thin wrapper around a LiveKit [Room] that exposes the control surface the
/// [VoiceController] needs (reference: `livekit_adapter.gd`).
///
/// Participant identity equals the Accord user ID (the server sets it), so the
/// UI can match LiveKit participants to voice states directly.
class VoiceSession {
  VoiceSession({MobileCallBridge? mobileBridge})
    : _mobileBridge = mobileBridge ?? MobileCallBridge();

  final MobileCallBridge _mobileBridge;
  Room? _room;
  EventsListener<RoomEvent>? _listener;
  VoiceSessionState _state = VoiceSessionState.disconnected;
  String? _lastError;
  bool _deafened = false;
  bool _intentionalDisconnect = false;

  String? _micError;

  /// How long [_awaitLocalParticipant] waits before giving up on the initial
  /// mic publish.
  static const _localParticipantTimeout = Duration(seconds: 10);

  /// Output (remote-audio) gain as a 0–2 multiplier, applied to every remote
  /// audio track via the WebRTC track volume.
  double _outputGain = 1;

  /// Our local per-participant and per-stream volumes (0–200 %, 0 = muted for
  /// us), keyed by participant identity (= Accord user ID) or
  /// `streamVolumeId(userId)` for screen-share audio. Absent entries play at
  /// 100 %.
  Map<String, int> _userVolumes = const {};

  /// Input (microphone) gain as a 0–2 multiplier; best-effort — not every
  /// platform honours setting volume on a capture track.
  double _inputGain = 1;

  /// Whether the user wants the mic live (i.e. not self-muted).
  bool _micWanted = false;

  /// Push-to-talk: the mic only transmits while [_pttPressed].
  bool _pushToTalk = false;
  bool _pttPressed = false;

  /// Microphone processing/quality preferences, applied to every capture.
  VoiceAudioOptions _audio = const VoiceAudioOptions();

  /// The selected microphone (null = system default), kept so a processing
  /// change restarts the capture on the same device.
  String? _inputDeviceId;

  /// Set when capture options change while muted so platforms that do not
  /// recreate the stream on unmute (e.g. Firefox) still restart capture.
  bool _captureOptionsDirty = false;

  /// Set when transmit bitrate changes before the RTP sender is ready so it
  /// can be applied once the mic track is active.
  bool _bitrateDirty = false;

  /// Local mic level (0–1) polled from the track's WebRTC `media-source`
  /// stats. [Participant.audioLevel] only updates from throttled server
  /// active-speaker reports, so the meter would lag on quiet input.
  double _localInputLevel = 0;
  Timer? _levelTimer;
  bool _pollingLevel = false;

  /// Fires on high-frequency room churn (active-speaker / audio-level reports),
  /// many times per second while anyone talks, so handlers must stay cheap.
  VoidCallback? onChanged;

  /// Fires only when the renderable track/participant set changes, so the video
  /// grid rebuilds on structural changes rather than on every speaker report.
  VoidCallback? onTracksChanged;

  /// Fires when a peer starts ([started]) or stops sharing their screen.
  void Function(String userId, {required bool started})? onRemoteStreamChanged;

  /// Peers whose screen share we chose to watch. Every other share stays
  /// unsubscribed — a tile says they are live, nothing downloads — until the
  /// user chooses to watch.
  final Set<String> _watchedStreams = {};

  /// Fires when the session transitions to a new lifecycle [state].
  void Function(VoiceSessionState state)? onStateChanged;

  /// Fires when the room disconnects. [intentional] is true for a local
  /// leave/teardown, false for a dropped connection. [removed] is true when
  /// the server kicked the participant from the room (e.g. a moderator move or
  /// disconnect).
  void Function({required bool intentional, bool removed})? onDisconnected;

  /// Fires when screen-sharing starts or stops asynchronously from outside
  /// [setScreenShareEnabled] (e.g. iOS ReplayKit Broadcast Extension starting
  /// after the picker closes, or the user stopping capture from the OS bar).
  void Function(bool active)? onScreenShareChanged;

  Room? get room => _room;
  VoiceSessionState get state => _state;
  String? get lastError => _lastError;

  /// Why the microphone is *not* live after the last [connect] (or the last
  /// [setMicEnabled] `true`): access denied, no capture device, or a failed
  /// publish. Null when the mic was published or wasn't requested.
  String? get micError => _micError;

  /// Our published camera track (null when the camera is off).
  VideoTrack? get localCameraTrack =>
      _videoTrackOf(_room?.localParticipant, TrackSource.camera);

  /// Our published screen-share track (null when not sharing).
  VideoTrack? get localScreenTrack =>
      _videoTrackOf(_room?.localParticipant, TrackSource.screenShareVideo);

  /// A remote participant's camera track, or null when they have none.
  VideoTrack? remoteCameraTrack(String userId) =>
      _videoTrackOf(_remoteByIdentity(userId), TrackSource.camera);

  /// A remote participant's screen-share track, or null when they aren't
  /// sharing (or we aren't watching it, see [setWatchingStream]).
  VideoTrack? remoteScreenTrack(String userId) =>
      _watchedStreams.contains(userId)
      ? _videoTrackOf(_remoteByIdentity(userId), TrackSource.screenShareVideo)
      : null;

  /// Whether [userId] has a screen share published, watched or not.
  bool remoteIsStreaming(String userId) =>
      _remoteByIdentity(userId)?.videoTrackPublications.any(
        (pub) => pub.source == TrackSource.screenShareVideo,
      ) ??
      false;

  /// Whether we have opted in to receiving [userId]'s screen share.
  bool isWatchingStream(String userId) => _watchedStreams.contains(userId);

  /// Starts or stops receiving [userId]'s screen share (video and its audio).
  Future<void> setWatchingStream(String userId, bool watch) async {
    if (watch) {
      _watchedStreams.add(userId);
    } else {
      _watchedStreams.remove(userId);
    }
    final participant = _remoteByIdentity(userId);
    if (participant is RemoteParticipant) {
      await syncScreenSharePublications(
        userId,
        participant.trackPublications.values,
      );
    }
    onTracksChanged?.call();
  }

  /// Applies the current watch state for [userId] to that peer's screen-share
  /// publications (video and audio), leaving non-screen-share tracks alone.
  @visibleForTesting
  Future<void> syncScreenSharePublications(
    String userId,
    Iterable<RemoteTrackPublication> publications,
  ) async {
    final watching = _watchedStreams.contains(userId);
    for (final pub in publications) {
      if (!isScreenShareSource(pub.source)) continue;
      await reconcilePublicationSubscription(pub, watchingStream: watching);
    }
  }

  /// Reconciles subscription state for all of [userId]'s [publications]:
  /// subscribes to non-screen-share tracks and watched screen shares, and
  /// unsubscribes from unwatched screen shares.
  @visibleForTesting
  Future<void> syncRemotePublications(
    String userId,
    Iterable<RemoteTrackPublication> publications,
  ) async {
    final watching = _watchedStreams.contains(userId);
    for (final pub in publications) {
      await reconcilePublicationSubscription(pub, watchingStream: watching);
    }
  }

  /// Ensures [pub] matches our selective-subscription policy: subscribed iff
  /// [shouldSubscribeToTrack] is true. Uses LiveKit's pure-signaling
  /// `subscribe()` / `unsubscribe()`, so behavior is identical on native and
  /// web.
  @visibleForTesting
  Future<void> reconcilePublicationSubscription(
    RemoteTrackPublication pub, {
    required bool watchingStream,
  }) async {
    final want = shouldSubscribeToTrack(
      source: pub.source,
      watchingStream: watchingStream,
    );
    if (want) {
      if (!pub.subscribed) {
        await _guardMedia('subscribe track', pub.subscribe);
      }
    } else {
      if (pub.subscribed) {
        await _guardMedia('unsubscribe stream', pub.unsubscribe);
      }
    }
  }

  /// Handles a peer's newly published track: subscribes immediately to non-
  /// screen-share tracks (and already-watched screen shares), leaves unwatched
  /// screen shares unsubscribed, and announces stream starts.
  @visibleForTesting
  Future<void> handleTrackPublished(
    String userId,
    RemoteTrackPublication pub,
  ) async {
    await reconcilePublicationSubscription(
      pub,
      watchingStream: _watchedStreams.contains(userId),
    );
    if (pub.source == TrackSource.screenShareVideo) {
      onRemoteStreamChanged?.call(userId, started: true);
    }
    onTracksChanged?.call();
  }

  /// Handles a peer's unpublished track: drops any watch state for a finished
  /// screen share so their next stream waits for an explicit click again.
  @visibleForTesting
  void handleTrackUnpublished(String userId, TrackSource source) {
    if (source == TrackSource.screenShareVideo) {
      _watchedStreams.remove(userId);
      onRemoteStreamChanged?.call(userId, started: false);
    }
    onTracksChanged?.call();
  }

  Future<void> _syncAllSubscriptions() async {
    final room = _room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      await syncRemotePublications(
        participant.identity,
        participant.trackPublications.values,
      );
    }
  }

  Participant? _remoteByIdentity(String userId) {
    final room = _room;
    if (room == null || userId.isEmpty) return null;
    for (final p in room.remoteParticipants.values) {
      if (p.identity == userId) return p;
    }
    return null;
  }

  VideoTrack? _videoTrackOf(Participant? participant, TrackSource source) =>
      activeVideoTrackOf(participant, source);

  /// User IDs (participant identities) currently speaking.
  Set<String> get speakingUserIds {
    final room = _room;
    if (room == null) return const {};
    final participants = <Participant>[
      if (room.localParticipant != null) room.localParticipant!,
      ...room.remoteParticipants.values,
    ];
    return {
      for (final p in participants)
        if (p.isSpeaking && p.identity.isNotEmpty) p.identity,
    };
  }

  /// Our local microphone level (0–1) for the mic-activity meter; zero while
  /// silent or muted.
  double get localAudioLevel => _localInputLevel;

  /// Whether LiveKit's server active-speaker report counts us as speaking.
  bool get localIsSpeaking => _room?.localParticipant?.isSpeaking ?? false;

  /// Connects to [url] with [token], reusing the single long-lived [Room].
  ///
  /// Never recreate the [Room] per call: disposing the old one leaves its
  /// native WebRTC `PeerConnection` + mic capture half-released, so the next
  /// publish throws `TrackPublishException` / `No active stream to cancel`.
  /// The Room is soft-disconnected between connects and only released in
  /// [dispose].
  Future<void> connect(
    String url,
    String token, {
    bool selfMute = false,
    bool selfDeaf = false,
    bool relayOnly = false,
    String? audioInputDeviceId,
    String? audioOutputDeviceId,
    int outputVolume = 100,
    int inputVolume = 100,
    Map<String, int>? userVolumes,
    VoiceAudioOptions? audio,
  }) async {
    _deafened = selfDeaf;
    _micWanted = !selfMute;
    _pttPressed = false;
    _outputGain = voiceGain(outputVolume);
    _inputGain = voiceGain(inputVolume);
    if (userVolumes != null) _userVolumes = userVolumes;
    if (audio != null) _audio = audio;
    _watchedStreams.clear();

    final captureDeviceId = normalizeDeviceId(audioInputDeviceId);
    _inputDeviceId = captureDeviceId;
    _captureOptionsDirty = false;
    _bitrateDirty = false;
    final room = _ensureRoom();

    // `_intentionalDisconnect` stays set until the new connection is up, so the
    // RoomDisconnectedEvent this triggers doesn't auto-reconnect.
    _intentionalDisconnect = true;
    if (room.connectionState != ConnectionState.disconnected) {
      _stopLevelPolling();
      await _stopLocalMedia();
      try {
        await room.disconnect();
      } catch (e) {
        debugPrint('LiveKit pre-connect disconnect error: $e');
      }
    }

    _setState(VoiceSessionState.connecting);
    _lastError = null;
    _micError = null;

    // Capture the mic before joining so the OS prompt appears at join and a
    // denied capture surfaces as [micError] instead of a silently skipped
    // publish.
    LocalAudioTrack? micTrack;
    if (!selfMute) {
      try {
        micTrack = await LocalAudioTrack.create(
          _audio.captureOptions(captureDeviceId),
        );
      } catch (e) {
        _micWanted = false;
        _micError = describeMicFailure(e);
        debugPrint('LiveKit mic capture failed: $e');
      }
    }

    try {
      await room.connect(
        url,
        token,
        connectOptions: voiceConnectOptions(relayOnly),
      );
      _intentionalDisconnect = false;
      if (micTrack != null) {
        // Ownership moves to the publication (or is released on failure).
        final track = micTrack;
        micTrack = null;
        await _publishMic(room, track);
      }
      if (selfDeaf) await _applyDeafen(true);
      await _applyTransmitGate();
      await _applyOutputDevice(audioOutputDeviceId);
      await _applyOutputGain();
      await _applyInputGain();
      _startLevelPolling();
      _setState(VoiceSessionState.connected);
    } catch (e) {
      _lastError = relayOnly
          ? 'Relay-only voice could not connect. The server needs a reachable '
                'TURN relay. Check the server configuration or turn off relay-only '
                'voice in Voice & Video settings. ($e)'
          : '$e';
      debugPrint('LiveKit connect failed: $e');
      await _releaseTrack(micTrack);
      await disconnect();
      // Cleanup emits a disconnected event. Preserve the failed outcome after
      // it finishes so the UI keeps the reason the join failed.
      _setState(VoiceSessionState.failed);
    }
  }

  /// Publishes the pre-captured microphone [track]; a failure is recorded in
  /// [micError] and the track released.
  Future<void> _publishMic(Room room, LocalAudioTrack track) async {
    try {
      final participant = await _awaitLocalParticipant(room);
      await participant.publishAudioTrack(
        track,
        publishOptions: _audio.publishOptions,
      );
    } catch (e) {
      _micWanted = false;
      _micError = describeMicFailure(e);
      debugPrint('LiveKit mic publish failed: $e');
      await _releaseTrack(track);
    }
  }

  /// `Room.connect` can resolve before the async join-response listener has
  /// created the local participant, which is only guaranteed once
  /// `RoomConnectedEvent` fires; wait for it rather than skip the publish.
  Future<LocalParticipant> _awaitLocalParticipant(Room room) async {
    final existing = room.localParticipant;
    if (existing != null) return existing;
    final listener = _listener;
    if (listener != null) {
      await listener.waitFor<RoomConnectedEvent>(
        duration: _localParticipantTimeout,
        onTimeout: () => throw TrackPublishException(
          'Timed out waiting for the room to finish connecting',
        ),
      );
    }
    final participant = room.localParticipant;
    if (participant == null) {
      throw TrackPublishException('Room connected without a local participant');
    }
    return participant;
  }

  /// Stops and disposes a local track we created but never published.
  Future<void> _releaseTrack(LocalTrack? track) async {
    if (track == null) return;
    await _guardMedia('release track', () async {
      await track.stop();
      await track.dispose();
    });
  }

  /// Lazily creates the one [Room] this session uses for its lifetime, wiring
  /// its listeners exactly once.
  Room _ensureRoom() {
    var room = _room;
    if (room != null) return room;
    room = Room(
      roomOptions: RoomOptions(
        defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(
          useiOSBroadcastExtension: _mobileBridge.isIOS,
        ),
        defaultAudioCaptureOptions: voiceAudioCaptureOptions(),
      ),
    );
    _room = room;
    room.addListener(_onRoomChanged);
    final listener = room.createListener();
    _listener = listener;
    _wireListener(listener);
    return room;
  }

  /// Stops any local capture so the native devices are released before we drop
  /// the socket. Each toggle is guarded: stopping an already-gone track throws
  /// "No active stream to cancel" on some platforms.
  Future<void> _stopLocalMedia() async {
    final participant = _room?.localParticipant;
    if (participant == null) return;
    await _guardMedia(
      'stop screen share',
      () => participant.setScreenShareEnabled(false),
    );
    await _mobileBridge.releaseScreenCapture();
    await _guardMedia('stop camera', () => participant.setCameraEnabled(false));
    await _guardMedia(
      'stop mic',
      () => participant.setMicrophoneEnabled(false),
    );
  }

  /// Leaves the channel (local intent — no auto-reconnect) but keeps the
  /// [Room] alive for reuse.
  Future<void> disconnect() async {
    _pttPressed = false;
    _micWanted = false;
    _watchedStreams.clear();
    final room = _room;
    if (room == null) return;
    _intentionalDisconnect = true;
    _captureOptionsDirty = false;
    _bitrateDirty = false;
    _stopLevelPolling();
    await _stopLocalMedia();
    try {
      await room.disconnect();
    } catch (e) {
      debugPrint('LiveKit disconnect error: $e');
    }
  }

  /// Mutes or unmutes the microphone. An unmute with no published mic creates
  /// and publishes the track (raising the OS prompt on mobile if needed).
  ///
  /// Returns null once the mic is in the requested state, or the user-facing
  /// reason an *unmute* failed. Muting never fails.
  Future<String?> setMicEnabled(bool enabled) async {
    final participant = _room?.localParticipant;
    if (participant == null) return null;
    _micWanted = enabled;
    try {
      final hasMic =
          participant.getTrackPublicationBySource(TrackSource.microphone) !=
          null;
      if (enabled && !hasMic) {
        // First unmute of a call joined muted: publish it ourselves so the
        // processing and quality preferences apply (the SDK helper would use
        // its defaults).
        final track = await LocalAudioTrack.create(
          _audio.captureOptions(_inputDeviceId),
        );
        try {
          await participant.publishAudioTrack(
            track,
            publishOptions: _audio.publishOptions,
          );
        } catch (_) {
          await _releaseTrack(track);
          rethrow;
        }
        _captureOptionsDirty = false;
        _bitrateDirty = false;
      } else {
        final track = _localMicTrack;
        String? prevTrackId;
        if (enabled && track is LocalAudioTrack) {
          track.currentOptions = _audio.captureOptions(_inputDeviceId);
          prevTrackId = track.mediaStreamTrack.id;
        }
        await participant.setMicrophoneEnabled(
          enabled,
          audioCaptureOptions: _audio.captureOptions(_inputDeviceId),
        );
        if (enabled && track is LocalAudioTrack) {
          if (_captureOptionsDirty && track.mediaStreamTrack.id == prevTrackId) {
            await track.restartTrack(_audio.captureOptions(_inputDeviceId));
          }
          _captureOptionsDirty = false;
          if (_bitrateDirty) {
            await _applyPublishBitrate(track);
          }
        }
      }
      if (enabled) {
        _micError = null;
        // Unmuting restarts the capture track, which drops the applied gain.
        await _applyInputGain();
        // In push-to-talk mode an unmute only arms the mic; the key opens it.
        await _applyTransmitGate();
      }
      return null;
    } catch (e) {
      debugPrint('LiveKit mic toggle failed: $e');
      if (!enabled) return null;
      _micWanted = false;
      return _micError = describeMicFailure(e);
    }
  }

  /// Silences (or restores) every remote participant's audio locally by
  /// toggling the audio subscriptions.
  Future<void> setDeafened(bool deafened) async {
    _deafened = deafened;
    await _applyDeafen(deafened);
  }

  /// Enables (or disables) the camera. When enabling, [width]/[height]/[fps]/
  /// [bitrate] shape the capture via [CameraCaptureOptions] so the configured
  /// video-quality settings take effect, and [deviceId] selects the camera.
  Future<void> setCameraEnabled(
    bool enabled, {
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    String? deviceId,
  }) async {
    CameraCaptureOptions? options;
    if (enabled && width != null && height != null) {
      options = CameraCaptureOptions(
        deviceId: normalizeDeviceId(deviceId),
        params: VideoParameters(
          dimensions: VideoDimensions(width, height),
          encoding: VideoEncoding(
            maxBitrate: bitrate ?? 1700000,
            maxFramerate: fps ?? 30,
          ),
        ),
      );
    }
    await _guardMedia(
      'camera',
      () => _room?.localParticipant?.setCameraEnabled(
        enabled,
        cameraCaptureOptions: options,
      ),
    );
  }

  /// Enables (or disables) screen sharing. When enabling, [sourceId] selects a
  /// specific screen or window (from the desktop source picker); a null/empty
  /// id falls back to the platform's own capture prompt. [width]/[height]/
  /// [fps]/[bitrate] shape both the capture and the *published encoding*;
  /// [motionPriority] decides what the encoder sacrifices first when it runs
  /// short of CPU/bandwidth.
  ///
  /// Capture options alone are not enough: without `VideoPublishOptions`,
  /// LiveKit falls back to its slide-oriented screen-share presets (720p caps
  /// at 800 kbps @ 5 fps, 1080p at 2.5 Mbps @ 15 fps), so we publish the track
  /// ourselves with an explicit `screenShareEncoding`.
  /// Returns whether the share is now in the requested state. Starting a
  /// share fails when the user cancels the platform picker (web
  /// `NotAllowedError`) or capture can't start; callers must not flip their
  /// own state on a false.
  Future<bool> setScreenShareEnabled(
    bool enabled, {
    String? sourceId,
    int? width,
    int? height,
    int? fps,
    int? bitrate,
    bool motionPriority = true,
    bool withAudio = false,
  }) async {
    final participant = _room?.localParticipant;
    if (participant == null) return false;

    if (!enabled) {
      await _guardMedia('screen share', () async {
        await participant.setScreenShareEnabled(false);
        final screenAudio = participant.getTrackPublicationBySource(
          TrackSource.screenShareAudio,
        );
        if (screenAudio != null) {
          await participant.removePublishedTrack(screenAudio.sid);
        }
      });
      await _mobileBridge.releaseScreenCapture();
      return true;
    }
    if (!await _mobileBridge.prepareScreenCapture()) return false;

    final config = buildScreenShareCaptureConfig(
      sourceId: sourceId,
      width: width,
      height: height,
      fps: fps,
      bitrate: bitrate,
      withAudio: withAudio,
      useiOSBroadcastExtension: _mobileBridge.isIOS,
    );

    final started = await _guardMedia(
      'screen share',
      () => _publishScreenShare(
        participant,
        options: config.options,
        encoding: config.encoding,
        motionPriority: motionPriority,
        withAudio: withAudio,
      ),
    );
    if (!started) {
      await _mobileBridge.releaseScreenCapture();
      return false;
    }
    if (_mobileBridge.isIOS &&
        participant.getTrackPublicationBySource(TrackSource.screenShareVideo) ==
            null) {
      // iOS opens the ReplayKit broadcast picker asynchronously; wait for
      // LocalTrackPublishedEvent to flip UI state once broadcasting begins.
      return false;
    }
    return true;
  }

  /// Publishes the screen-share track with an explicit encoding.
  ///
  /// `LocalParticipant.setScreenShareEnabled` takes no publish options, so we
  /// create and publish the track directly to pass them. Two exceptions fall
  /// back to the SDK helper:
  ///  * iOS, where starting a share means activating the broadcast extension
  ///    (`BroadcastManager`) — logic that only lives inside the helper;
  ///  * an already-published share, where the helper's unmute path is correct.
  ///
  /// On the fallback paths we still tune the live sender afterwards, which is
  /// the one knob reachable post-publish.
  Future<void> _publishScreenShare(
    LocalParticipant participant, {
    required ScreenShareCaptureOptions options,
    required VideoEncoding encoding,
    required bool motionPriority,
    bool withAudio = false,
  }) async {
    // Games want frames; slides/code want pixels. LiveKit's own default for a
    // screen-share track is `maintainResolution`, i.e. exactly the wrong half
    // of that trade for the case this setting exists to fix.
    final degradation = motionPriority
        ? DegradationPreference.maintainFramerate
        : DegradationPreference.maintainResolution;

    final existing = participant.getTrackPublicationBySource(
      TrackSource.screenShareVideo,
    );
    final isIOS = _mobileBridge.isIOS;

    if (existing != null || isIOS) {
      await participant.setScreenShareEnabled(
        true,
        captureScreenAudio: withAudio && !isIOS,
        screenShareCaptureOptions: options,
      );
      await _applyScreenShareDegradation(participant, degradation);
      return;
    }

    // With audio, the platform capture prompt may also return the shared
    // tab/screen sound (desktop browsers); elsewhere it is video only.
    final tracks = withAudio
        ? await LocalVideoTrack.createScreenShareTracksWithAudio(options)
        : <LocalTrack>[await LocalVideoTrack.createScreenShareTrack(options)];
    final track = tracks.whereType<LocalVideoTrack>().first;
    final audioTracks = tracks.whereType<LocalAudioTrack>().toList();
    try {
      await participant.publishVideoTrack(
        track,
        publishOptions: VideoPublishOptions(
          screenShareEncoding: encoding,
          // One layer, all of the budget. Simulcast would split the bitrate
          // across a half-resolution duplicate and double the encode cost — a
          // bad trade when the whole point is sustaining 60 fps at full detail.
          simulcast: false,
          degradationPreference: degradation,
        ),
      );
    } catch (_) {
      for (final t in tracks) {
        await _releaseTrack(t);
      }
      rethrow;
    }
    await _fitAndroidCapture(track, options.params.dimensions);
    for (final audio in audioTracks) {
      try {
        await participant.publishAudioTrack(
          audio,
          publishOptions: screenShareAudioPublishOptions,
        );
      } catch (e) {
        debugPrint('LiveKit screen-share audio publish failed: $e');
        await _releaseTrack(audio);
      }
    }
  }

  /// Android ignores the requested capture size and hands over the whole
  /// display panel; scale the encoder down to [target] instead so high-DPI
  /// phones do not freeze under a full-resolution encode.
  Future<void> _fitAndroidCapture(
    LocalVideoTrack track,
    VideoDimensions target,
  ) async {
    final source = _mobileBridge.androidCaptureLongSide;
    final sender = track.sender;
    if (source == null || sender == null) return;
    final params = sender.parameters;
    final encodings = params.encodings;
    if (encodings == null || encodings.isEmpty) return;
    final scale = captureDownscale(
      sourceLongSide: source,
      targetLongSide: math.max(target.width, target.height),
    );
    for (final encoding in encodings) {
      encoding.scaleResolutionDownBy = scale;
    }
    await _guardMedia('screen share scale', () => sender.setParameters(params));
  }

  /// Applies [preference] to the published screen-share sender, for the paths
  /// where the track was published by the SDK helper rather than by us.
  Future<void> _applyScreenShareDegradation(
    LocalParticipant participant,
    DegradationPreference preference,
  ) async {
    final track = participant
        .getTrackPublicationBySource(TrackSource.screenShareVideo)
        ?.track;
    if (track is LocalVideoTrack) {
      await track.setDegradationPreference(preference);
    }
  }

  /// Switches the active microphone to [deviceId] (empty = system default),
  /// restarting the live mic capture so it takes effect mid-call while keeping
  /// the active processing options.
  Future<void> setAudioInputDevice(String deviceId) async {
    final participant = _room?.localParticipant;
    if (participant == null) return;
    await _guardMedia('input device', () async {
      if (deviceId.isNotEmpty) await rtc.Helper.selectAudioInput(deviceId);
      _inputDeviceId = normalizeDeviceId(deviceId);
      final shouldCapture = _micWanted || participant.isMicrophoneEnabled();
      final captureOptions = _audio.captureOptions(_inputDeviceId);
      final track = _localMicTrack;
      if (track is LocalAudioTrack) {
        track.currentOptions = captureOptions;
        if (shouldCapture) {
          await track.restartTrack(captureOptions);
          _captureOptionsDirty = false;
          await _applyInputGain();
          await _applyTransmitGate();
        } else {
          _captureOptionsDirty = true;
        }
        return;
      }
      if (shouldCapture) {
        await participant.setMicrophoneEnabled(false);
        await participant.setMicrophoneEnabled(
          true,
          audioCaptureOptions: captureOptions,
        );
        await _applyInputGain();
        await _applyTransmitGate();
      }
    });
  }

  /// Switches the speaker/output device (empty = default). Only meaningful
  /// where `canPickAudioOutputDevice` is true — i.e. everywhere but iOS and
  /// web, which is where the settings page offers the picker.
  Future<void> setAudioOutputDevice(String deviceId) =>
      _applyOutputDevice(deviceId);

  /// Switches push-to-talk on or off. On, the mic stays closed until
  /// [setPushToTalkPressed]`(true)`; off, it follows the mute state again.
  Future<void> setPushToTalk(bool enabled) async {
    _pushToTalk = enabled;
    _pttPressed = false;
    await _applyTransmitGate();
  }

  /// The push-to-talk key (or button) went down / up.
  Future<void> setPushToTalkPressed(bool pressed) async {
    if (_pttPressed == pressed) return;
    _pttPressed = pressed;
    await _applyTransmitGate();
  }

  /// Opens or closes the published mic for push-to-talk without stopping the
  /// capture, so pressing the key transmits instantly. A self-muted mic is left
  /// alone: push-to-talk never overrides mute.
  Future<void> _applyTransmitGate() async {
    final track = _localMicTrack;
    if (track is! LocalAudioTrack || !_micWanted) return;
    final open = micTransmits(
      micWanted: _micWanted,
      pushToTalk: _pushToTalk,
      pttPressed: _pttPressed,
    );
    await _guardMedia(
      'push-to-talk',
      () => open
          ? track.unmute(stopOnMute: false)
          : track.mute(stopOnMute: false),
    );
  }

  /// Applies new microphone processing and quality preferences. Processing
  /// changes restart an active capture immediately (or defer until unmute
  /// while muted); bitrate changes update the active RTP sender live without
  /// tearing down the publication.
  Future<void> setAudioOptions(VoiceAudioOptions audio) async {
    if (audio == _audio) return;
    final prev = _audio;
    _audio = audio;
    final track = _localMicTrack;
    if (track is! LocalAudioTrack) return;

    if (audio.captureDiffersFrom(prev)) {
      final captureOptions = audio.captureOptions(_inputDeviceId);
      track.currentOptions = captureOptions;
      if (!track.muted) {
        await _guardMedia(
          'audio processing',
          () => track.restartTrack(captureOptions),
        );
        _captureOptionsDirty = false;
        await _applyInputGain();
      } else {
        _captureOptionsDirty = true;
      }
    }

    if (audio.highQuality != prev.highQuality) {
      await _applyPublishBitrate(track);
    }
  }

  /// Updates the active microphone RTP sender's max bitrate live so toggling
  /// high-quality audio takes effect immediately without unpublishing the
  /// track (which on Linux would leak a native sender under
  /// `kLiveKitSkipNativeRelease`).
  Future<void> _applyPublishBitrate(LocalAudioTrack track) async {
    final sender = track.sender;
    final maxBitrate = _audio.publishOptions.encoding?.maxBitrate;
    if (sender == null || maxBitrate == null) {
      _bitrateDirty = true;
      return;
    }
    final applied = await _guardMedia('audio bitrate', () async {
      final params = sender.parameters;
      applyAudioBitrateParameters(params, maxBitrate);
      final ok = await sender.setParameters(params);
      if (!ok) {
        throw StateError('RTCRtpSender.setParameters returned false');
      }
      track.lastPublishOptions = _audio.publishOptions;
    });
    _bitrateDirty = !applied;
  }

  /// Sets the remote-audio output volume from a 0–200 percentage.
  Future<void> setOutputVolume(int percent) async {
    _outputGain = voiceGain(percent);
    await _applyOutputGain();
  }

  /// Replaces our per-participant and per-stream volumes ([userVolumes]:
  /// identity or `streamVolumeId(identity)` → 0–200 %, 0 = muted for us) and
  /// re-applies every remote audio track's gain.
  Future<void> setUserVolumes(Map<String, int> userVolumes) async {
    _userVolumes = userVolumes;
    await _applyOutputGain();
  }

  /// Sets the microphone input volume from a 0–200 percentage (best-effort).
  Future<void> setInputVolume(int percent) async {
    _inputGain = voiceGain(percent);
    await _applyInputGain();
  }

  Future<void> _applyOutputDevice(String? deviceId) async {
    if (deviceId == null || deviceId.isEmpty) return;
    await _guardMedia(
      'output device',
      () => rtc.Helper.selectAudioOutput(deviceId),
    );
  }

  Future<void> _applyOutputGain() async {
    final room = _room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        final track = pub.track;
        if (track != null) {
          await _setRemoteVolume(
            track,
            _gainFor(participant.identity, source: pub.source),
          );
        }
      }
    }
  }

  /// The gain for [userId]'s audio: global output × their own volume, or ×
  /// their stream volume for screen-share audio ([source]).
  double _gainFor(String userId, {TrackSource? source}) => participantGain(
    outputGain: _outputGain,
    userVolumePercent:
        _userVolumes[source == TrackSource.screenShareAudio
            ? streamVolumeId(userId)
            : userId],
    maxGain: kIsWeb ? maxWebTrackGain : maxNativeTrackGain,
  );

  Future<void> _setRemoteVolume(Track track, double gain) async {
    if (track is RemoteAudioTrack) {
      await _guardMedia('volume', () => track.setVolume(gain));
    } else {
      await _setTrackVolume(track.mediaStreamTrack, gain);
    }
  }

  Future<void> _applyInputGain() async {
    final track = _localMicTrack;
    if (track != null) {
      await _setTrackVolume(track.mediaStreamTrack, _inputGain);
    }
  }

  void _startLevelPolling() {
    _levelTimer?.cancel();
    _levelTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _pollInputLevel(),
    );
  }

  void _stopLevelPolling() {
    _levelTimer?.cancel();
    _levelTimer = null;
    _localInputLevel = 0;
  }

  Future<void> _pollInputLevel() async {
    if (_pollingLevel) return; // a previous getStats call is still in flight
    _pollingLevel = true;
    try {
      final track = _localMicTrack;
      if (track is LocalAudioTrack) {
        final stats = await track.getSenderStats();
        _localInputLevel = (stats?.audioSourceStats?.audioLevel ?? 0)
            .toDouble();
      } else {
        _localInputLevel = 0; // muted/unpublished — nothing to measure
      }
    } catch (_) {
      // Transient stats failures shouldn't disturb the meter.
    } finally {
      _pollingLevel = false;
    }
  }

  /// One poll of the link's WebRTC counters for the connection-info panel:
  /// our microphone's outbound stream and every participant's inbound audio
  /// (keyed by user ID). Streams whose stats aren't available yet are left
  /// out; failures yield an empty snapshot rather than an error.
  Future<VoiceLinkSnapshot> collectStats() async {
    final room = _room;
    if (room == null) return const VoiceLinkSnapshot();
    VoiceStreamSample? outgoing;
    final mic = _localMicTrack;
    if (mic is LocalAudioTrack) {
      try {
        final s = await mic.getSenderStats();
        if (s != null) {
          outgoing = VoiceStreamSample(
            timestampMs: webRtcStatsTimestampToMs(s.timestamp, isWeb: kIsWeb),
            bytes: s.bytesSent ?? 0,
            packets: s.packetsSent ?? 0,
            packetsLost: s.packetsLost,
            jitterSeconds: s.jitter,
            roundTripSeconds: s.roundTripTime,
            codec: s.mimeType,
            channels: s.channels,
            clockRate: s.clockRate,
          );
        }
      } catch (_) {}
    }
    final incoming = <String, VoiceStreamSample>{};
    for (final participant in room.remoteParticipants.values) {
      if (participant.identity.isEmpty) continue;
      for (final pub in participant.audioTrackPublications) {
        if (pub.source != TrackSource.microphone) continue;
        final track = pub.track;
        if (track is! RemoteAudioTrack) continue;
        try {
          final s = await track.getReceiverStats();
          if (s == null) continue;
          incoming[participant.identity] = VoiceStreamSample(
            timestampMs: webRtcStatsTimestampToMs(s.timestamp, isWeb: kIsWeb),
            bytes: s.bytesReceived ?? 0,
            packets: s.packetsReceived ?? 0,
            packetsLost: s.packetsLost,
            jitterSeconds: s.jitter,
            concealedSamples: s.concealedSamples,
            totalSamplesDuration: s.totalSamplesDuration,
            codec: s.mimeType,
            channels: s.channels,
            clockRate: s.clockRate,
          );
        } catch (_) {}
      }
    }
    return VoiceLinkSnapshot(
      outgoing: outgoing,
      incoming: incoming,
      quality: room.localParticipant?.connectionQuality.name ?? 'unknown',
    );
  }

  AudioTrack? get _localMicTrack {
    final participant = _room?.localParticipant;
    if (participant == null) return null;
    for (final pub in participant.audioTrackPublications) {
      if (pub.source == TrackSource.microphone) {
        final track = pub.track;
        if (track is AudioTrack) return track;
      }
    }
    return null;
  }

  Future<void> _setTrackVolume(rtc.MediaStreamTrack track, double gain) async {
    await _guardMedia('volume', () => rtc.Helper.setVolume(gain, track));
  }

  /// Runs a LiveKit media toggle, logging platform/plugin errors (e.g. "No
  /// active stream to cancel" when the OS already tore the capture down)
  /// instead of letting them crash the app.
  Future<bool> _guardMedia(String what, Future<void>? Function() op) async {
    try {
      await op();
      return true;
    } catch (e) {
      debugPrint('LiveKit $what toggle failed: $e');
      return false;
    }
  }

  Future<void> _applyDeafen(bool deafened) async {
    final room = _room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      for (final pub in participant.audioTrackPublications) {
        if (!pub.subscribed) continue;
        if (deafened) {
          await pub.disable();
        } else {
          await pub.enable();
        }
      }
    }
    if (!deafened) await _applyOutputGain();
  }

  void _wireListener(EventsListener<RoomEvent> listener) {
    listener
      ..on<RoomConnectedEvent>((_) {
        unawaited(_syncAllSubscriptions());
        onTracksChanged?.call();
      })
      ..on<TrackSubscribedEvent>((e) async {
        if (!shouldSubscribeToTrack(
          source: e.publication.source,
          watchingStream: _watchedStreams.contains(e.participant.identity),
        )) {
          await _guardMedia('unsubscribe stream', e.publication.unsubscribe);
          return;
        }
        if (e.publication.kind == TrackType.AUDIO) {
          // Keep new remote audio muted while deafened, else apply our gain.
          if (_deafened) {
            await e.publication.disable();
          } else {
            final track = e.track;
            if (track is AudioTrack) {
              await _setRemoteVolume(
                track,
                _gainFor(e.participant.identity, source: e.publication.source),
              );
            }
          }
        }
        onTracksChanged?.call();
      })
      ..on<TrackUnsubscribedEvent>((_) => onTracksChanged?.call())
      // A camera turned off and back on is muted/unmuted, not re-subscribed;
      // without these the tile kept showing the avatar until something else
      // changed.
      ..on<TrackMutedEvent>((_) => onTracksChanged?.call())
      ..on<TrackUnmutedEvent>((_) => onTracksChanged?.call())
      ..on<TrackPublishedEvent>((e) {
        unawaited(handleTrackPublished(e.participant.identity, e.publication));
      })
      ..on<TrackUnpublishedEvent>((e) {
        handleTrackUnpublished(e.participant.identity, e.publication.source);
      })
      ..on<TrackStreamStateUpdatedEvent>((_) => onTracksChanged?.call())
      ..on<LocalTrackPublishedEvent>((e) {
        if (e.publication.source == TrackSource.screenShareVideo) {
          onScreenShareChanged?.call(true);
        }
        onTracksChanged?.call();
      })
      ..on<LocalTrackUnpublishedEvent>((e) {
        if (e.publication.source == TrackSource.screenShareVideo) {
          unawaited(_mobileBridge.releaseScreenCapture());
          onScreenShareChanged?.call(false);
        }
        onTracksChanged?.call();
      })
      ..on<ParticipantConnectedEvent>((_) => onTracksChanged?.call())
      ..on<ParticipantDisconnectedEvent>((e) {
        _watchedStreams.remove(e.participant.identity);
        onTracksChanged?.call();
      })
      ..on<RoomDisconnectedEvent>((e) {
        final intentional =
            _intentionalDisconnect ||
            e.reason == DisconnectReason.clientInitiated;
        _setState(VoiceSessionState.disconnected);
        onDisconnected?.call(
          intentional: intentional,
          removed: e.reason == DisconnectReason.participantRemoved,
        );
      })
      ..on<RoomReconnectingEvent>((_) {
        _setState(VoiceSessionState.reconnecting);
      })
      ..on<RoomReconnectedEvent>((_) {
        if (!_deafened) unawaited(_applyOutputGain());
        unawaited(_syncAllSubscriptions());
        _setState(VoiceSessionState.connected);
      });
  }

  void _onRoomChanged() => onChanged?.call();

  void _setState(VoiceSessionState next) {
    if (_state == next) return;
    _state = next;
    onStateChanged?.call(next);
  }

  /// Releases the room and listeners for good.
  Future<void> dispose() async {
    _watchedStreams.clear();
    final room = _room;
    if (room == null) return;
    _intentionalDisconnect = true;
    _captureOptionsDirty = false;
    _bitrateDirty = false;
    _stopLevelPolling();
    await _stopLocalMedia();
    room.removeListener(_onRoomChanged);
    await _listener?.dispose();
    _listener = null;
    _room = null;
    try {
      await room.disconnect();
      await room.dispose();
    } catch (e) {
      debugPrint('LiveKit teardown error: $e');
    }
  }
}

/// Builds the [ScreenShareCaptureOptions] and [VideoEncoding] for a screen
/// share from the chosen target dimensions, frame rate, and bitrate ceiling.
({ScreenShareCaptureOptions options, VideoEncoding encoding})
buildScreenShareCaptureConfig({
  String? sourceId,
  int? width,
  int? height,
  int? fps,
  int? bitrate,
  bool withAudio = false,
  bool useiOSBroadcastExtension = false,
}) {
  final resolvedFps = fps ?? defaultScreenShareFps;
  final resolvedBitrate = bitrate ?? defaultScreenShareBitrate;
  final dimensions = (width != null && height != null)
      ? VideoDimensions(width, height)
      : const VideoDimensions(1280, 720);
  final encoding = VideoEncoding(
    maxBitrate: resolvedBitrate,
    maxFramerate: resolvedFps,
  );
  final options = ScreenShareCaptureOptions(
    useiOSBroadcastExtension: useiOSBroadcastExtension,
    sourceId: (sourceId != null && sourceId.isNotEmpty) ? sourceId : null,
    maxFrameRate: resolvedFps.toDouble(),
    captureScreenAudio: withAudio,
    params: VideoParameters(dimensions: dimensions, encoding: encoding),
  );
  return (options: options, encoding: encoding);
}

/// Whether [source] belongs to a screen share (video or its accompanying audio).
bool isScreenShareSource(TrackSource source) =>
    source == TrackSource.screenShareVideo ||
    source == TrackSource.screenShareAudio;

/// Whether a remote publication with [source] should be subscribed.
///
/// Microphone and camera tracks subscribe automatically; screen-share video
/// and audio stay unsubscribed until the user opts in via [watchingStream].
bool shouldSubscribeToTrack({
  required TrackSource source,
  required bool watchingStream,
}) => !isScreenShareSource(source) || watchingStream;

/// Picks the first live (unmuted) [VideoTrack] for [source] from
/// [participant]'s video publications. A muted track (camera turned off) has
/// no frames and returns null so the tile shows the avatar instead.
@visibleForTesting
VideoTrack? activeVideoTrackOf(Participant? participant, TrackSource source) {
  if (participant == null) return null;
  for (final pub in participant.videoTrackPublications) {
    if (pub.source == source && !pub.muted) {
      final track = pub.track;
      if (track is VideoTrack) return track;
    }
  }
  return null;
}

/// Keep both the relay policy and selective-subscription mode explicit on
/// every initial connection and reconnect.
ConnectOptions voiceConnectOptions(bool relayOnly) => ConnectOptions(
  autoSubscribe: false,
  rtcConfiguration: RTCConfiguration(
    iceTransportPolicy: relayOnly
        ? RTCIceTransportPolicy.relay
        : RTCIceTransportPolicy.all,
  ),
);

/// Updates [params] in place so every RTP encoding targets [maxBitrate],
/// seeding a single encoding entry when the platform returned an empty list.
void applyAudioBitrateParameters(rtc.RTCRtpParameters params, int maxBitrate) {
  final encodings = params.encodings;
  if (encodings == null || encodings.isEmpty) {
    params.encodings = [rtc.RTCRtpEncoding(maxBitrate: maxBitrate)];
    return;
  }
  for (final encoding in encodings) {
    encoding.maxBitrate = maxBitrate;
  }
}
