import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// Requests Android's system MediaProjection screen-capture consent dialog.
typedef AndroidCapturePermissionRequester = Future<bool> Function();

/// Reads the native display's long side in physical pixels, or null when no
/// display metrics are available.
typedef DisplayLongSideReader = int? Function();

/// Bridges Daccord's voice session with native Android and iOS call & screen
/// capture services over the `com.daccord.app/mobile_call` [MethodChannel].
///
/// * **Android:** runs `VoiceCallService` (`FOREGROUND_SERVICE_MICROPHONE`
///   ongoing notification with Mute/Unmute and Disconnect actions + Bluetooth
///   headset button support) and `ScreenCaptureService`
///   (`FOREGROUND_SERVICE_MEDIA_PROJECTION`, required on Android 14+ before
///   opening a `MediaProjection` capture).
/// * **iOS:** configures `AVAudioSession` background audio + CallKit
///   (`CXProvider`, with `MPRemoteCommandCenter` fallback) for Lock Screen,
///   Dynamic Island, and Bluetooth headset Mute/Disconnect controls, and posts
///   `iOS_BroadcastRequestStop` when stopping a ReplayKit screen share.
/// * **Desktop & Web:** clean no-op; never invokes platform channels.
class MobileCallBridge {
  MobileCallBridge({
    MethodChannel? channel,
    TargetPlatform? platformOverride,
    bool? isWebOverride,
    AndroidCapturePermissionRequester? requestAndroidCapturePermission,
    DisplayLongSideReader? readDisplayLongSide,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _platformOverride = platformOverride,
       _isWebOverride = isWebOverride,
       _requestAndroidCapturePermission =
           requestAndroidCapturePermission ??
           rtc.Helper.requestCapturePermission,
       _readDisplayLongSide = readDisplayLongSide ?? _defaultReadDisplayLongSide;

  static const String channelName = 'com.daccord.app/mobile_call';

  final MethodChannel _channel;
  final TargetPlatform? _platformOverride;
  final bool? _isWebOverride;
  final AndroidCapturePermissionRequester _requestAndroidCapturePermission;
  final DisplayLongSideReader _readDisplayLongSide;

  /// Fired when a native control (Android notification button, Bluetooth
  /// headset hook, or iOS fallback remote command) asks to toggle mute.
  VoidCallback? onToggleMute;

  /// Fired when a native control (iOS CallKit `CXSetMutedCallAction`) asks for
  /// an explicit mute state.
  void Function(bool muted)? onSetMute;

  /// Fired when a native control (Android notification Disconnect button,
  /// Bluetooth end-call button, or iOS CallKit `CXEndCallAction`) ends the
  /// call.
  VoidCallback? onDisconnect;

  bool _attached = false;
  bool _callActive = false;
  bool _screenCaptureActive = false;
  String? _lastChannelName;
  bool? _lastMuted;

  bool get _isWeb => _isWebOverride ?? kIsWeb;
  TargetPlatform get _platform => _platformOverride ?? defaultTargetPlatform;

  bool get isAndroid => !_isWeb && _platform == TargetPlatform.android;
  bool get isIOS => !_isWeb && _platform == TargetPlatform.iOS;
  bool get isMobile => isAndroid || isIOS;

  bool get isAttached => _attached;
  bool get isCallActive => _callActive;
  bool get isScreenCaptureActive => _screenCaptureActive;

  /// The long side, in pixels, of what Android's screen capture produces: the
  /// whole display at its native size. Null elsewhere, where capture honours
  /// the requested resolution.
  int? get androidCaptureLongSide {
    if (!isAndroid) return null;
    return _readDisplayLongSide();
  }

  /// Registers the native-to-Dart method handler on mobile platforms.
  void attach() {
    if (!isMobile || _attached) return;
    _attached = true;
    _channel.setMethodCallHandler(handleMethodCall);
  }

  /// Unregisters the native-to-Dart method handler and resets local tracking.
  void detach() {
    if (!_attached) return;
    _attached = false;
    _channel.setMethodCallHandler(null);
  }

  /// Handles an incoming action from Android (`VoiceCallService`) or iOS
  /// (`MobileVoiceCallManager`). Exposed for unit tests.
  @visibleForTesting
  Future<dynamic> handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'toggleMute':
        onToggleMute?.call();
        return null;
      case 'setMute':
        final args = call.arguments;
        if (args is Map && args['muted'] is bool) {
          onSetMute?.call(args['muted'] as bool);
        }
        return null;
      case 'disconnect':
        onDisconnect?.call();
        return null;
      default:
        return null;
    }
  }

  /// Announces an active voice call to the mobile OS (ongoing notification on
  /// Android, CallKit / background audio session on iOS).
  Future<void> startCall({
    required String channelName,
    required bool muted,
  }) async {
    if (!isMobile) return;
    attach();
    final label = channelName.trim().isEmpty ? 'Voice call' : channelName.trim();
    _callActive = true;
    _lastChannelName = label;
    _lastMuted = muted;
    try {
      await _channel.invokeMethod<void>('startCall', <String, Object>{
        'channelName': label,
        'muted': muted,
      });
    } on MissingPluginException {
      _callActive = false;
      _lastChannelName = null;
      _lastMuted = null;
    } catch (e) {
      debugPrint('MobileCallBridge.startCall failed: $e');
    }
  }

  /// Updates the active mobile OS call surface (e.g. mute/unmute label or
  /// channel name). Deduplicates identical updates.
  Future<void> updateCall({String? channelName, required bool muted}) async {
    if (!isMobile || !_callActive) return;
    final resolvedName = (channelName != null && channelName.trim().isNotEmpty)
        ? channelName.trim()
        : (_lastChannelName ?? 'Voice call');
    if (resolvedName == _lastChannelName && muted == _lastMuted) return;
    _lastChannelName = resolvedName;
    _lastMuted = muted;
    try {
      await _channel.invokeMethod<void>('updateCall', <String, Object>{
        'channelName': resolvedName,
        'muted': muted,
      });
    } catch (e) {
      debugPrint('MobileCallBridge.updateCall failed: $e');
    }
  }

  /// Tears down the native mobile call notification / CallKit session.
  Future<void> stopCall() async {
    if (!isMobile || !_callActive) return;
    _callActive = false;
    _lastChannelName = null;
    _lastMuted = null;
    try {
      await _channel.invokeMethod<void>('stopCall');
    } catch (e) {
      debugPrint('MobileCallBridge.stopCall failed: $e');
    }
  }

  /// Prepares Android 14+ for screen capture: requests MediaProjection consent
  /// first, then starts the `mediaProjection` foreground service required
  /// before `flutter_webrtc` calls `getMediaProjection`. Always returns true
  /// on non-Android platforms.
  Future<bool> prepareScreenCapture() async {
    if (!isAndroid) return true;
    final granted = await _requestAndroidCapturePermission();
    if (!granted) return false;
    try {
      final ready =
          await _channel.invokeMethod<bool>('startScreenCapture') ?? false;
      if (ready) _screenCaptureActive = true;
      return ready;
    } catch (e) {
      debugPrint('MobileCallBridge.prepareScreenCapture failed: $e');
      return false;
    }
  }

  /// Releases the platform screen-capture service once sharing stops: stops
  /// Android's `ScreenCaptureService`, or signals iOS's ReplayKit Broadcast
  /// Extension (`iOS_BroadcastRequestStop`) to finish.
  Future<void> releaseScreenCapture() async {
    if (isAndroid) {
      if (!_screenCaptureActive) return;
      _screenCaptureActive = false;
      try {
        await _channel.invokeMethod<void>('stopScreenCapture');
      } catch (e) {
        debugPrint('MobileCallBridge.releaseScreenCapture failed: $e');
      }
      return;
    }
    if (isIOS) {
      try {
        await _channel.invokeMethod<void>('stopScreenCapture');
      } catch (e) {
        debugPrint('MobileCallBridge.releaseScreenCapture (iOS) failed: $e');
      }
    }
  }

  static int? _defaultReadDisplayLongSide() {
    final displays = PlatformDispatcher.instance.displays;
    if (displays.isEmpty) return null;
    final size = displays.first.size;
    return math.max(size.width, size.height).round();
  }
}
