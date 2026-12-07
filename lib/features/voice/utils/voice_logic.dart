/// Pure decision logic for the voice stack, extracted so it can be unit-tested
/// without a native LiveKit `Room`.
library;

import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/services/voice_session.dart'
    show VoiceSessionState;
import 'package:bonfire/features/voice/utils/stage_logic.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable, kIsWeb, visibleForTesting;
import 'package:livekit_client/livekit_client.dart'
    show AudioCaptureOptions, AudioEncoding, AudioPublishOptions;

/// Converts a 0–200% volume preference into a WebRTC gain multiplier (0.0–2.0),
/// clamping out-of-range input. Gain is applied per remote track; 100% is
/// unity.
double voiceGain(num volumePercent) =>
    (volumePercent / 100).clamp(0.0, 2.0).toDouble();

/// Highest gain a remote track gets on native platforms, where WebRTC scales
/// the decoded audio itself.
const double maxNativeTrackGain = 2.0;

/// Highest gain on the web, where remote audio plays through an
/// `HTMLAudioElement` whose `volume` cannot exceed 1.
const double maxWebTrackGain = 1.0;

/// Highest remote volume percentage the UI slider offers for [isWeb]:
/// 100 % on the web (where `HTMLAudioElement.volume` cannot exceed 1.0) and
/// 200 % on native platforms.
int maxRemoteVolumePercent({required bool isWeb}) => isWeb ? 100 : 200;

/// Forces [effectiveMaxRemoteVolumePercent] in tests, which run on the Dart VM
/// where `kIsWeb` is always false. Null in production.
@visibleForTesting
int? debugMaxRemoteVolumePercent;

/// Highest remote volume percentage offered by volume sliders on the current
/// platform (100 % on the web, 200 % on native).
int get effectiveMaxRemoteVolumePercent =>
    debugMaxRemoteVolumePercent ?? maxRemoteVolumePercent(isWeb: kIsWeb);

/// The volume entry for [userId]'s screen-share audio. Kept beside their voice
/// volume (same maps, same 0–200 %), so a loud stream can be turned down
/// without making their voice quiet too.
String streamVolumeId(String userId) => '$userId#stream';

/// The gain for one remote participant's audio: our global output gain times
/// that participant's own volume ([userVolumePercent], 100 when unset),
/// clamped to [maxGain]. Zero when they are muted for us.
double participantGain({
  required double outputGain,
  int? userVolumePercent,
  bool locallyMuted = false,
  double maxGain = maxNativeTrackGain,
}) {
  if (locallyMuted) return 0;
  final userGain = voiceGain(userVolumePercent ?? 100);
  return (outputGain * userGain).clamp(0.0, maxGain).toDouble();
}

/// Whether the microphone should transmit right now: the user hasn't muted
/// it, and in push-to-talk mode the key or hold-to-talk button is active.
bool micTransmits({
  required bool micWanted,
  required bool pushToTalk,
  required bool pttPressed,
}) => micWanted && (!pushToTalk || pttPressed);

/// Delay before push-to-talk closes the mic after release, so the end of the
/// last word isn't clipped.
const Duration pushToTalkReleaseDelay = Duration(milliseconds: 200);

/// Whether the physical key [usbHidUsage] may trigger push-to-talk even while
/// a text input has focus: non-typing modifier keys (Ctrl, Alt, Meta) and
/// function keys (F1–F24). Printable keys (including the default backquote)
/// and Shift are suppressed while typing.
bool isPushToTalkAllowedWhileTyping(int usbHidUsage) {
  final isFunctionKey =
      (usbHidUsage >= 0x0007003a && usbHidUsage <= 0x00070045) || // F1–F12
      (usbHidUsage >= 0x00070068 && usbHidUsage <= 0x00070073); // F13–F24
  if (isFunctionKey) return true;
  return usbHidUsage == 0x000700e0 || // Control Left
      usbHidUsage == 0x000700e2 || // Alt Left
      usbHidUsage == 0x000700e3 || // Meta Left
      usbHidUsage == 0x000700e4 || // Control Right
      usbHidUsage == 0x000700e6 || // Alt Right
      usbHidUsage == 0x000700e7; // Meta Right
}

/// Whether a push-to-talk key press should open transmission given the current
/// text-input focus state.
bool shouldTriggerPushToTalkKeyDown({
  required int usbHidUsage,
  required bool textInputFocused,
}) => !textInputFocused || isPushToTalkAllowedWhileTyping(usbHidUsage);

/// Publish options for a screen share's sound: music bitrate in stereo and no
/// DTX, which would cut quiet passages of a video or game.
const AudioPublishOptions screenShareAudioPublishOptions = AudioPublishOptions(
  name: 'screen_share_audio',
  encoding: AudioEncoding.presetMusicHighQualityStereo,
  dtx: false,
);

/// Microphone processing and quality preferences for a voice session. The
/// processing flags ask the platform's WebRTC stack (where supported) to clean
/// up the capture; [highQuality] raises the mono Opus bitrate from 96 kbps to
/// 128 kbps for music or instruments.
@immutable
class VoiceAudioOptions {
  const VoiceAudioOptions({
    this.noiseSuppression = true,
    this.echoCancellation = true,
    this.autoGainControl = true,
    this.highQuality = false,
  });

  final bool noiseSuppression;
  final bool echoCancellation;
  final bool autoGainControl;
  final bool highQuality;

  /// Bitrate for ordinary voice: 96 kbps Opus (full band). LiveKit's own
  /// default speech preset (24–32 kbps) sounds noticeably muffled.
  static const AudioEncoding voiceEncoding = AudioEncoding(maxBitrate: 96000);

  /// Bitrate when [highQuality] is on: 128 kbps mono Opus. A microphone is one
  /// channel; LiveKit's stereo preset would split half its bits on a duplicate.
  static const AudioEncoding highQualityEncoding = AudioEncoding(
    maxBitrate: 128000,
  );

  /// Capture options for the microphone [deviceId] (null = system default).
  AudioCaptureOptions captureOptions(String? deviceId) => AudioCaptureOptions(
    deviceId: normalizeDeviceId(deviceId),
    noiseSuppression: noiseSuppression,
    echoCancellation: echoCancellation,
    autoGainControl: autoGainControl,
    // Voice isolation and high-pass filtering are noise-shaping filters; keep
    // them tied to noise suppression so turning it off passes unprocessed audio.
    voiceIsolation: noiseSuppression,
    highPassFilter: noiseSuppression,
    // WebRTC's typing-noise detection ducks and chops speech on keystrokes.
    typingNoiseDetection: false,
  );

  /// Publish options for the microphone track. DTX is off so discontinuous
  /// transmission does not mute between words and clip the first syllable
  /// after pauses; RED resends audio redundantly to cover packet loss.
  AudioPublishOptions get publishOptions => highQuality
      ? const AudioPublishOptions(
          encoding: highQualityEncoding,
          dtx: false,
          red: true,
        )
      : const AudioPublishOptions(
          encoding: voiceEncoding,
          dtx: false,
          red: true,
        );

  /// Whether any capture-time filter differs from [other] (requiring a capture
  /// restart rather than only a live sender bitrate update).
  bool captureDiffersFrom(VoiceAudioOptions other) =>
      noiseSuppression != other.noiseSuppression ||
      echoCancellation != other.echoCancellation ||
      autoGainControl != other.autoGainControl;

  @override
  bool operator ==(Object other) =>
      other is VoiceAudioOptions &&
      other.noiseSuppression == noiseSuppression &&
      other.echoCancellation == echoCancellation &&
      other.autoGainControl == autoGainControl &&
      other.highQuality == highQuality;

  @override
  int get hashCode => Object.hash(
    noiseSuppression,
    echoCancellation,
    autoGainControl,
    highQuality,
  );

  @override
  String toString() =>
      'VoiceAudioOptions(ns: $noiseSuppression, aec: $echoCancellation, '
      'agc: $autoGainControl, highQuality: $highQuality)';
}

/// The microphone preferences stored in [settings].
VoiceAudioOptions voiceAudioOptionsOf(AccordSettings settings) =>
    VoiceAudioOptions(
      noiseSuppression: settings.voiceNoiseSuppression,
      echoCancellation: settings.voiceEchoCancellation,
      autoGainControl: settings.voiceAutoGainControl,
      highQuality: settings.voiceHighQualityAudio,
    );

/// Normalises a selected audio/video device id: a null or empty id means
/// "system default" and is represented as null (what the capture options
/// expect).
String? normalizeDeviceId(String? deviceId) =>
    (deviceId == null || deviceId.isEmpty) ? null : deviceId;

/// Microphone capture options shared across initial join, unmute, and device
/// switching.
///
/// Enables the high-pass filter to trim sub-voice rumble and disables
/// WebRTC's typing-noise detection, which ducks and chops speech on keystrokes
/// while the noise suppressor already handles key clicks. Both map to optional
/// WebRTC constraints, so platforms that do not expose them ignore them
/// cleanly.
AudioCaptureOptions voiceAudioCaptureOptions({String? deviceId}) =>
    AudioCaptureOptions(
      deviceId: normalizeDeviceId(deviceId),
      highPassFilter: true,
      typingNoiseDetection: false,
    );

/// Frame rate used for a screen share when the caller doesn't pass one.
/// Matches `AccordSettings.defaultScreenShareFps`.
const int defaultScreenShareFps = 60;

/// Send-bitrate ceiling used for a screen share when the caller doesn't pass
/// one. Matches `AccordSettings.screenShareBitrate` at its 720p60 default.
const int defaultScreenShareBitrate = 3000000;

/// Forces [screenShareCapturesApp] in tests so widget and unit tests can
/// exercise mobile self-share behaviour without running on a mobile host.
@visibleForTesting
bool? debugScreenShareCapturesApp;

/// Whether screen sharing captures the entire display including this app.
///
/// True on Android and iOS, where rendering our own local screen-share track
/// inside the call grid or PiP would film itself in an endless mirror loop and
/// saturate the encoder. Desktops share a chosen monitor or window instead.
bool get screenShareCapturesApp =>
    debugScreenShareCapturesApp ??
    (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS));

/// How far the encoder scales a screen capture down so its long side fits
/// [targetLongSide]: Android captures the whole panel at its native size
/// (e.g. 1440×3200 on many phones) regardless of the requested capture
/// dimensions, and encoding that in full stalls phones. Never scales up.
double captureDownscale({
  required int sourceLongSide,
  required int targetLongSide,
}) {
  if (sourceLongSide <= 0 || targetLongSide <= 0) return 1;
  final scale = sourceLongSide / targetLongSide;
  return scale > 1 ? scale : 1;
}

/// Whether the controller should attempt an auto-reconnect after a session
/// disconnect: only for an unintentional drop while we still believe we're
/// connected, and only once per drop (the one-shot guard, re-checked on the
/// serialized queue by `_reconnectLocked`).
bool shouldAutoReconnect({
  required bool intentional,
  required bool stillConnected,
  required bool alreadyAttempted,
}) => !intentional && stillConnected && !alreadyAttempted;

/// How long to wait after the server removes us from a LiveKit room before
/// reconnecting on our own: long enough for the gateway to say why (a move or
/// a disconnect).
const Duration removedReconnectGrace = Duration(seconds: 2);

/// Whether a move announced for [fromChannelId] to [toChannelId] applies to a
/// session in [currentChannelId]: we must still be where the move started, and
/// not already at its destination.
bool isMoveForUs({
  required String? currentChannelId,
  required String? fromChannelId,
  required String toChannelId,
}) {
  if (currentChannelId == null || currentChannelId == toChannelId) {
    return false;
  }
  return fromChannelId == null ||
      fromChannelId.isEmpty ||
      fromChannelId == currentChannelId;
}

/// Whether fresh credentials (token refresh / SFU move) should reconnect a
/// session in [state]: only once it has dropped, failed or is reconnecting, so
/// a healthy or still-connecting session isn't churned.
bool needsReconnect(VoiceSessionState state) =>
    state == VoiceSessionState.disconnected ||
    state == VoiceSessionState.failed ||
    state == VoiceSessionState.reconnecting;

/// How long after a click on a voice channel row a second click still counts as
/// a double-click (Discord's fast path: double-click joins). Deliberately a
/// touch longer than Material's 300ms so the gesture is forgiving — it's the
/// only join affordance that costs no extra pointer travel.
const Duration voiceDoubleTapWindow = Duration(milliseconds: 400);

/// Whether a click at [now] following a previous click at [lastTapAt] on the
/// same row should be treated as the join gesture.
///
/// The channel row detects this itself instead of adding an `onDoubleTap` to its
/// `InkWell`: with a double-tap recognizer in the arena Flutter delays every
/// single tap until the double-tap timer expires, which would make simply
/// *selecting* a channel feel laggy. Selection stays instant; the second click
/// joins.
bool isVoiceDoubleTap(DateTime? lastTapAt, DateTime now) =>
    lastTapAt != null &&
    !now.isBefore(lastTapAt) &&
    now.difference(lastTapAt) <= voiceDoubleTapWindow;

/// The voice-bar message shown when the microphone could not be captured
/// because the OS denied (or has not granted) microphone access.
const String micPermissionDeniedMessage =
    'Microphone access is unavailable — enable it in Settings';

/// Whether a failed microphone capture/publish was a *permission* failure, as
/// opposed to a device/transport problem.
///
/// The error surfaces differently per platform: iOS and web reject
/// `getUserMedia` with a DOMException named `NotAllowedError`
/// (`FlutterRTCMediaStream.m`, "step 10 Permission Failure"), Android's
/// `GetUserMediaImpl` fails with a `PermissionDenied`-style message, and
/// flutter_webrtc's Dart layer wraps both in a plain
/// `'Unable to getUserMedia: …'` string — so this matches on the message text
/// rather than on a type.
bool isMicPermissionError(Object error) {
  final text = '$error'.toLowerCase();
  return text.contains('notallowederror') ||
      text.contains('permissiondenied') ||
      text.contains('permission');
}

/// The user-facing message for a microphone that could not be published at
/// join/unmute time. A permission failure gets the actionable Settings hint;
/// anything else keeps the platform's reason so the voice bar says *why*.
String describeMicFailure(Object error) {
  if (isMicPermissionError(error)) return micPermissionDeniedMessage;
  final reason = '$error'.replaceFirst('Unable to getUserMedia: ', '').trim();
  return reason.isEmpty
      ? 'Microphone unavailable'
      : 'Microphone unavailable: $reason';
}

/// Why the server won't carry our voice right now (a moderator muted or
/// deafened us, the channel denies `speak`, or we're in a stage audience), or
/// null when it will.
String? voiceSpeakBlockedReason({
  required bool serverMute,
  required bool serverDeaf,
  required bool suppressed,
  bool stage = false,
}) {
  if (serverDeaf) return 'A moderator has deafened you.';
  if (serverMute) return 'A moderator has muted you.';
  if (suppressed && stage) return stageAudienceReason;
  if (suppressed) return "You don't have permission to speak in this channel.";
  return null;
}

/// The user-facing reason a voice join failed, from the server's error
/// [message] (null keeps the generic fallback).
String voiceJoinErrorMessage(String? message) => switch (message) {
  'channel_full' => 'This voice channel is full.',
  null || '' => 'Failed to join voice channel',
  _ => message,
};

/// A channel's `user_limit` as a number (the model keeps the raw JSON), or
/// null when unset or not a number.
int? voiceUserLimit(Object? raw) => switch (raw) {
  final int limit => limit,
  final num limit when limit.isFinite => limit.toInt(),
  final String limit => int.tryParse(limit.trim()),
  _ => null,
};

/// The occupancy shown beside a voice channel: `3` for an open channel with
/// people in it, `3/10` for a capped one (shown even when empty), or null.
String? voiceOccupancyLabel(int count, Object? userLimit) {
  final limit = voiceUserLimit(userLimit);
  if (limit != null && limit > 0) return '$count/$limit';
  return count > 0 ? '$count' : null;
}

/// Whether a capped voice channel has reached or exceeded its participant cap.
bool isVoiceChannelFull(int count, Object? userLimit) {
  final limit = voiceUserLimit(userLimit);
  return limit != null && limit > 0 && count >= limit;
}

/// Identifies a tile in the voice video grid by participant and track kind
/// (`isScreen: false` for camera/avatar, `isScreen: true` for screen share),
/// because one user can have both tiles visible simultaneously.
typedef SpotlightKey = ({String userId, bool isScreen});

/// Returns the index in [tiles] that should be spotlighted, or `-1` when no
/// tile should be spotlighted (so the plain grid is used).
///
/// When [spotlight] is set, matches both `userId` and `isScreen` so selecting a
/// participant's screen share does not match their camera/avatar tile. When
/// [spotlight] is null, prioritizes a remote participant's screen share
/// (`userId != myId`) over [myId]'s own screen share.
int resolveSpotlightIndex(
  List<SpotlightKey> tiles, {
  SpotlightKey? spotlight,
  String? myId,
}) {
  if (spotlight != null) {
    return tiles.indexWhere((t) => t == spotlight);
  }
  final remoteScreen = tiles.indexWhere((t) => t.isScreen && t.userId != myId);
  return remoteScreen >= 0
      ? remoteScreen
      : tiles.indexWhere((t) => t.isScreen);
}
