import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
// `dart:io` isn't available on web; universal_io's Platform reports an empty
// environment there, which is the right answer for this check anyway.
import 'package:universal_io/io.dart' show Platform;

/// Plays short UI sound effects (messages, mentions, voice join/leave/mute/
/// deafen) and the call ringtone. Reference:
/// `../daccord/scripts/autoload/sound_manager.gd`.
///
/// A global singleton ([soundManager]) rather than a Riverpod provider: it has
/// no observable state, and call sites just fire one-shot plays.
/// Enablement/volume are mirrored from `AccordSettings` by `MainWindow`.
class SoundManager {
  SoundManager._();

  /// Asset paths are resolved relative to `assets/` by audioplayers.
  static const _sounds = <String, String>{
    'message_received': 'sfx/message_received.wav',
    'mention_received': 'sfx/mention_received.wav',
    'message_sent': 'sfx/message_sent.wav',
    'member_join': 'sfx/message_received.wav',
    'voice_join': 'sfx/voice_join.wav',
    'voice_leave': 'sfx/voice_leave.wav',
    // Peers entering/leaving our channel reuse the join/leave chimes.
    'peer_join': 'sfx/voice_join.wav',
    'peer_leave': 'sfx/voice_leave.wav',
    'mute': 'sfx/mute.wav',
    'unmute': 'sfx/unmute.wav',
    'deafen': 'sfx/deafen.wav',
    'undeafen': 'sfx/undeafen.wav',
    // A screen share starting or ending.
    'stream_start': 'sfx/stream_start.wav',
    'stream_stop': 'sfx/stream_stop.wav',
    // The ringtones, for a one-shot preview from Settings; calls loop them
    // through [startRingtone].
    'ringtone': 'sfx/ringtone.wav',
    'ring_outgoing': 'sfx/ring_outgoing.wav',
  };

  /// The sounds the user can switch off one by one in Settings ›
  /// Notifications, as (name, label). Names are the keys [play] and
  /// [startRingtone] are called with.
  static const List<(String, String)> userSounds = [
    ('message_received', 'Message'),
    ('mention_received', 'Mention'),
    ('message_sent', 'Message sent'),
    ('voice_join', 'Voice connected'),
    ('voice_leave', 'Voice disconnected'),
    ('peer_join', 'Someone joins your voice channel'),
    ('peer_leave', 'Someone leaves your voice channel'),
    ('mute', 'Mute'),
    ('unmute', 'Unmute'),
    ('deafen', 'Deafen'),
    ('undeafen', 'Undeafen'),
    ('stream_start', 'Stream started'),
    ('stream_stop', 'Stream ended'),
    ('ringtone', 'Incoming call'),
    ('ring_outgoing', 'Outgoing call'),
  ];

  static const _poolSize = 4;

  /// Silences every playback path, and stops any [AudioPlayer] from being
  /// constructed at all.
  ///
  /// Defaults to true under `flutter test`, where `audioplayers` has no
  /// platform implementation: a chime fired from code under test would throw
  /// `MissingPluginException` from an un-awaited async gap and fail whichever
  /// test happened to be running. Settable so a test can opt back in.
  static bool silent = Platform.environment.containsKey('FLUTTER_TEST');

  /// Lazy so a silent manager never builds a player.
  late final List<AudioPlayer> _pool = List.generate(
    _poolSize,
    (_) => AudioPlayer(),
  );
  int _next = 0;
  bool _initialized = false;

  /// Dedicated looping player for the incoming/outgoing call ringtone, separate
  /// from the one-shot SFX pool so it can sustain across a ring.
  late final AudioPlayer _ringPlayer = AudioPlayer();
  bool _ringing = false;

  /// Set once a player can't be created — e.g. Linux without GStreamer's
  /// `playbin` (gstreamer1.0-plugins-base), where the audioplayers_linux fork
  /// rejects `create` instead of aborting the app. Every later sound then
  /// no-ops rather than failing again on each chime.
  bool _unavailable = false;

  /// Whether the app currently has focus. The generic `message_received` sound
  /// only plays while unfocused (mentions always play).
  bool focused = true;

  /// Mirrors `AccordSettings.soundsEnabled`.
  bool enabled = true;

  /// Mirrors `AccordSettings.sfxVolume` (0.0–1.0).
  double volume = 1.0;

  /// Mirrors `AccordSettings.disabledSounds`: names [play] and
  /// [startRingtone] stay silent for. [preview] ignores it.
  Set<String> disabledSounds = const {};

  /// Whether a LiveKit voice session is live. `VoiceController` raises this
  /// before the media session connects and clears it after it disconnects; see
  /// [allowsOneShotInCall] for what it gates.
  bool voiceSessionActive = false;

  void init() {
    if (silent || _initialized) return;
    _initialized = true;
    for (final player in _pool) {
      unawaited(_probe(() => player.setReleaseMode(ReleaseMode.stop)));
    }
    unawaited(_probe(() => _ringPlayer.setReleaseMode(ReleaseMode.loop)));
    _applyAudioContext();
    // Lives for the app's lifetime; the binding keeps it registered.
    AppLifecycleListener(
      onStateChange: (state) => focused = state == AppLifecycleState.resumed,
    );
  }

  /// Configures how our players interact with the platform audio session, once
  /// at startup, so nothing about a chime ever has to change while a voice
  /// call is live. Mobile only — the desktop/web backends have no such context.
  ///
  /// Android: applied per player rather than through `AudioPlayer.global`,
  /// because `audioplayers_android` bakes the global default into a player at
  /// creation and our players already exist. (Both paths also write
  /// `AudioManager.mode`/`isSpeakerphoneOn` — at startup that is harmless;
  /// mid-call it would undo flutter_webrtc's `MODE_IN_COMMUNICATION`, which is
  /// exactly why this is never called again later.)
  ///
  /// iOS: `audioplayers_darwin` has a single global `AVAudioSession` category,
  /// so it is set once via the global scope.
  void _applyAudioContext() {
    if (kIsWeb) return;
    final context = audioContextFor(defaultTargetPlatform);
    if (context == null) return;
    Future<void> apply(Future<void> Function() op, String what) async {
      try {
        await op();
      } catch (e) {
        debugPrint('SoundManager: $what audio context failed: $e');
      }
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(
        apply(() => AudioPlayer.global.setAudioContext(context), 'global'),
      );
      return;
    }
    for (final player in _pool) {
      unawaited(apply(() => player.setAudioContext(context), 'sfx'));
    }
    unawaited(apply(() => _ringPlayer.setAudioContext(context), 'ringtone'));
  }

  /// The audioplayers context for our SFX and ringtone players on [platform],
  /// or null where the backend has none (desktop, web). Pure so the choice can
  /// be unit-tested without the plugin.
  ///
  /// * **Android** — `audioFocus: none`: a chime must not request (and on
  ///   completion abandon) audio focus while flutter_webrtc's `AudioSwitch`
  ///   holds it for the call, and outside a call a 300 ms chime has no business
  ///   pausing whatever is playing. Everything else stays at the plugin
  ///   defaults so volume/routing semantics are unchanged (media stream,
  ///   `MODE_NORMAL` — only ever written at startup, see [_applyAudioContext]).
  /// * **iOS** — `playback` + `mixWithOthers`: the plugin default minus the
  ///   "interrupt other apps" behaviour. The category itself is irrelevant to a
  ///   call: LiveKit reconfigures the session to `playAndRecord`/`voiceChat`
  ///   through `RTCAudioSession` when the first audio track appears
  ///   (`packages/livekit_client/lib/src/track/audio_management.dart`).
  static AudioContext? audioContextFor(TargetPlatform platform) {
    switch (platform) {
      case TargetPlatform.android:
        return AudioContext(
          android: const AudioContextAndroid(
            contentType: AndroidContentType.sonification,
            audioFocus: AndroidAudioFocus.none,
          ),
        );
      case TargetPlatform.iOS:
        return AudioContext(
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playback,
            options: const {AVAudioSessionOptions.mixWithOthers},
          ),
        );
      case TargetPlatform.fuchsia:
      case TargetPlatform.linux:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
        return null;
    }
  }

  /// Whether a one-shot chime may play while a voice session is live.
  ///
  /// False only on iOS. There, `audioplayers_darwin` calls
  /// `AVAudioSession.setActive(false)` on the shared session every time a
  /// one-shot finishes and no other player is running
  /// (`WrappedMediaPlayer.onSoundComplete` → `controlAudioSession` →
  /// `AudioContext.activateAudioSession(active: false)`). That is the very
  /// session WebRTC's `RTCAudioSession` is driving the call through, and
  /// deactivating it underneath WebRTC stops capture and playback — the
  /// "connected, permission granted, no audio either way" call. No
  /// `AudioContext` avoids that call, so in-call chimes are skipped on iOS.
  /// The looping ringtone is unaffected: a loop resumes on completion, so the
  /// session is only ever re-*activated*, and `stopRingtone` doesn't touch it.
  ///
  /// Android's backend only requests/abandons audio focus around playback,
  /// which [audioContextFor] turns off, so chimes are safe there; web and
  /// desktop have no shared session at all.
  static bool allowsOneShotInCall({
    required TargetPlatform platform,
    required bool isWeb,
  }) => isWeb || platform != TargetPlatform.iOS;

  /// Pure decision half of [play] and [preview]: returns the asset path
  /// (relative to `assets/`) to play for [name], or null for silence.
  ///
  /// When [isPreview] is true (the Settings "Listen" button), [disabledSounds]
  /// is ignored so a user can audition a muted sound before re-enabling it.
  static String? assetForSound(
    String name, {
    required bool enabled,
    required double volume,
    Set<String> disabledSounds = const {},
    bool isPreview = false,
    bool voiceSessionActive = false,
    TargetPlatform platform = TargetPlatform.linux,
    bool isWeb = false,
  }) {
    if (!enabled || volume <= 0.0) return null;
    if (!isPreview && disabledSounds.contains(name)) return null;
    if (voiceSessionActive &&
        !allowsOneShotInCall(platform: platform, isWeb: isWeb)) {
      return null;
    }
    return _sounds[name];
  }

  /// Pure decision half of [startRingtone]: returns the asset path to loop, or
  /// null when ringing should not start.
  static String? assetForRingtone({
    required bool outgoing,
    required bool enabled,
    required double volume,
    required bool alreadyRinging,
    Set<String> disabledSounds = const {},
  }) {
    if (alreadyRinging || !enabled || volume <= 0.0) return null;
    final key = outgoing ? 'ring_outgoing' : 'ringtone';
    if (disabledSounds.contains(key)) return null;
    return _sounds[key];
  }

  /// Plays the named SFX from [_sounds]. No-ops when disabled, individually
  /// muted in [disabledSounds], muted via [volume], or unknown — and, while a
  /// voice session is live, on the platforms where a one-shot would break the
  /// call's audio session ([allowsOneShotInCall]).
  Future<void> play(String name) async {
    if (silent || _unavailable) return;
    final asset = assetForSound(
      name,
      enabled: enabled,
      volume: volume,
      disabledSounds: disabledSounds,
      voiceSessionActive: voiceSessionActive,
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
    );
    if (asset == null) return;
    await _playAsset(asset);
  }

  /// Plays [name] regardless of [disabledSounds] — the Settings page's
  /// "Listen" button.
  Future<void> preview(String name) async {
    if (silent || _unavailable) return;
    final asset = assetForSound(
      name,
      enabled: enabled,
      volume: volume,
      disabledSounds: disabledSounds,
      isPreview: true,
      voiceSessionActive: voiceSessionActive,
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
    );
    if (asset == null) return;
    await _playAsset(asset);
  }

  Future<void> _playAsset(String asset) async {
    final player = _pool[_next];
    _next = (_next + 1) % _poolSize;
    await _quietly(() async {
      await player.setVolume(volume.clamp(0.0, 1.0).toDouble());
      await player.play(AssetSource(asset));
    });
  }

  /// The first call on a player waits for the platform to create it, so a
  /// failure here means there is no audio backend: stop trying from then on.
  Future<void> _probe(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      if (!_unavailable) {
        debugPrint('SoundManager: no audio backend, sounds disabled: $e');
      }
      _unavailable = true;
    }
  }

  /// Runs a player call, logging a failure instead of letting it escape: most
  /// call sites fire sounds without awaiting them, so a thrown error would
  /// surface as an unhandled async error on every chime.
  Future<void> _quietly(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      if (!_unavailable) debugPrint('SoundManager: playback failed: $e');
    }
  }

  /// Pure decision half of [playForMessage]: the SFX name to play, or null for
  /// silence.
  ///
  /// [isMention] folds together direct, role, and `@everyone` mentions;
  /// [isVisibleChannel] is true when the message lands in the channel the user
  /// is currently looking at. [enabled]/[volume]/[focused] mirror the
  /// instance fields so the decision can be exercised with explicit state.
  static String? soundForMessage({
    required bool isMention,
    required bool isVisibleChannel,
    required bool focused,
    required bool enabled,
    required double volume,
    bool isMemberJoin = false,
  }) {
    // Disabled or muted: never chime, regardless of the message.
    if (!enabled || volume <= 0.0) return null;
    if (isMemberJoin) return 'member_join';
    // The currently-open channel never chimes (you can see the message).
    if (isVisibleChannel) return null;
    if (isMention) return 'mention_received';
    if (!focused) return 'message_received';
    return null;
  }

  /// Plays the SFX (if any) [soundForMessage] picks for an incoming message.
  void playForMessage({
    required bool isMention,
    required bool isVisibleChannel,
    bool isMemberJoin = false,
  }) {
    final name = soundForMessage(
      isMention: isMention,
      isVisibleChannel: isVisibleChannel,
      focused: focused,
      enabled: enabled,
      volume: volume,
      isMemberJoin: isMemberJoin,
    );
    if (name != null) play(name);
  }

  /// Chimes when a *peer* enters or leaves the voice channel we're sitting in;
  /// silent for our own state changes and whenever we aren't in voice.
  /// [joinedChannel] is the peer's new channel, [leftChannel] their previous
  /// one, [myVoiceChannel] the channel we're in (null when not in voice).
  void playForVoiceState({
    required bool isSelf,
    required String? joinedChannel,
    required String? leftChannel,
    required String? myVoiceChannel,
  }) {
    if (isSelf || myVoiceChannel == null) return;
    if (joinedChannel == myVoiceChannel) {
      play('peer_join');
    } else if (leftChannel == myVoiceChannel) {
      play('peer_leave');
    }
  }

  /// Starts looping the incoming-call ringtone until [stopRingtone]. No-ops if
  /// already ringing, disabled, individually muted in [disabledSounds], or
  /// muted via [volume].
  Future<void> startRingtone({bool outgoing = false}) async {
    if (silent || _unavailable) return;
    final asset = assetForRingtone(
      outgoing: outgoing,
      enabled: enabled,
      volume: volume,
      alreadyRinging: _ringing,
      disabledSounds: disabledSounds,
    );
    if (asset == null) return;
    _ringing = true;
    await _quietly(() async {
      await _ringPlayer.setVolume(volume.clamp(0.0, 1.0).toDouble());
      await _ringPlayer.play(AssetSource(asset));
    });
  }

  /// Stops the call ringtone loop.
  Future<void> stopRingtone() async {
    if (!_ringing) return;
    _ringing = false;
    await _quietly(_ringPlayer.stop);
  }
}

/// App-wide SFX player. Initialized in `main`, configured by `MainWindow`.
final soundManager = SoundManager._();
