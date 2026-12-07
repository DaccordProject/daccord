import 'dart:async';

import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/features/voice/utils/hotkey_keycode_map.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Shared method channel name implemented by the native macOS
/// (`macos/Runner/GlobalHotkeys.swift`) and Linux (`linux/global_hotkeys.cc`)
/// runners.
const MethodChannel globalHotkeysChannel = MethodChannel(
  'com.daccord.app/global_hotkeys',
);

GlobalVoiceAction? _parseAction(Object? raw) => switch (raw) {
  'pushToTalk' => GlobalVoiceAction.pushToTalk,
  'toggleMute' => GlobalVoiceAction.toggleMute,
  'toggleDeafen' => GlobalVoiceAction.toggleDeafen,
  _ => null,
};

GlobalHotkeyBackendKind _parseBackendKind(
  Object? raw,
  GlobalHotkeyBackendKind fallback,
) => switch (raw) {
  'windows' => GlobalHotkeyBackendKind.windows,
  'macos' => GlobalHotkeyBackendKind.macos,
  'linuxX11' => GlobalHotkeyBackendKind.linuxX11,
  'linuxWaylandPortal' => GlobalHotkeyBackendKind.linuxWaylandPortal,
  'noop' => GlobalHotkeyBackendKind.noop,
  _ => fallback,
};

GlobalHotkeyAvailability _parseAvailability(Object? raw) => switch (raw) {
  'available' => GlobalHotkeyAvailability.available,
  'permissionRequired' => GlobalHotkeyAvailability.permissionRequired,
  'portalUnavailable' => GlobalHotkeyAvailability.portalUnavailable,
  _ => GlobalHotkeyAvailability.unsupported,
};

/// Base class for native method-channel-backed [GlobalHotkeyBackend]s (macOS
/// and Linux).
abstract class _ChannelGlobalHotkeyBackend extends GlobalHotkeyBackend {
  _ChannelGlobalHotkeyBackend({MethodChannel? channel})
    : channel = channel ?? globalHotkeysChannel {
    this.channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel channel;
  final _events = StreamController<GlobalHotkeyEvent>.broadcast();

  bool _isActive = false;
  bool _watchesPushToTalk = false;
  bool _watchesVoiceChords = false;
  bool _disposed = false;
  GlobalHotkeyConfig? _activeConfig;

  @override
  bool get isActive => _isActive;

  @override
  bool get watchesPushToTalk => _isActive && _watchesPushToTalk;

  @override
  bool get watchesVoiceChords => _isActive && _watchesVoiceChords;

  @override
  Stream<GlobalHotkeyEvent> get events => _events.stream;

  Future<void> _handleNativeCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method != 'onHotkeyEvent') return;
    final args = call.arguments;
    if (args is! Map) return;
    final action = _parseAction(args['action']);
    if (action == null) return;
    final pressed = args['pressed'] as bool? ?? true;
    if (!_events.isClosed) {
      _events.add(GlobalHotkeyEvent(action: action, pressed: pressed));
    }
  }

  @override
  Future<void> stop() async {
    _isActive = false;
    _watchesPushToTalk = false;
    _watchesVoiceChords = false;
    _activeConfig = null;
    try {
      await channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Runner predates global_hotkeys channel.
    } catch (e) {
      debugPrint('Global hotkeys stop failed: $e');
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    channel.setMethodCallHandler(null);
    await stop();
    await _events.close();
  }
}

/// macOS [GlobalHotkeyBackend] backed by `macos/Runner/GlobalHotkeys.swift`
/// (`CGEventTap` / `NSEvent` global monitor + Input Monitoring permission).
class MacOsGlobalHotkeyBackend extends _ChannelGlobalHotkeyBackend {
  MacOsGlobalHotkeyBackend({super.channel});

  @override
  GlobalHotkeyBackendKind get kind => GlobalHotkeyBackendKind.macos;

  @override
  Future<GlobalHotkeyStatus> checkStatus() async {
    if (_disposed) return const GlobalHotkeyStatus.unsupported();
    try {
      final result = await channel.invokeMapMethod<String, dynamic>(
        'checkStatus',
      );
      if (result == null) {
        return const GlobalHotkeyStatus.unsupported(
          'macOS global hotkey channel returned no status.',
        );
      }
      final permissionGranted = result['permissionGranted'] as bool? ?? false;
      final available = result['available'] as bool? ?? permissionGranted;
      final detail = result['detail'] as String?;
      if (!permissionGranted) {
        return GlobalHotkeyStatus(
          availability: GlobalHotkeyAvailability.permissionRequired,
          backend: GlobalHotkeyBackendKind.macos,
          detail:
              detail ??
              'Grant Input Monitoring permission in System Settings to use '
                  'voice hotkeys while another app is focused.',
        );
      }
      return GlobalHotkeyStatus(
        availability: available
            ? GlobalHotkeyAvailability.available
            : GlobalHotkeyAvailability.unsupported,
        backend: GlobalHotkeyBackendKind.macos,
        detail: detail,
      );
    } on MissingPluginException {
      return const GlobalHotkeyStatus.unsupported(
        'Native macOS global hotkey support is unavailable in this build.',
      );
    } catch (e) {
      debugPrint('macOS global hotkeys checkStatus failed: $e');
      return const GlobalHotkeyStatus.unsupported();
    }
  }

  @override
  Future<GlobalHotkeyStatus> start(GlobalHotkeyConfig config) async {
    if (_disposed) return const GlobalHotkeyStatus.unsupported();
    if (_isActive && _activeConfig == config) {
      return checkStatus();
    }
    if (config.isEmpty) {
      await stop();
      return checkStatus();
    }

    final pttKeyCode = config.pushToTalkUsage != null
        ? macOsKeyCodeForHid(config.pushToTalkUsage!)
        : null;
    final chords = <Map<String, Object>>[];
    void addChord(String action, GlobalHotkeyChord? chord) {
      if (chord == null || chord.isUnbound) return;
      final keyCode = macOsKeyCodeForHid(chord.usbHidUsage);
      if (keyCode == null) return;
      chords.add({
        'action': action,
        'keyCode': keyCode,
        'control': chord.control,
        'shift': chord.shift,
        'alt': chord.alt,
        'meta': chord.meta,
      });
    }

    addChord('toggleMute', config.toggleMute);
    addChord('toggleDeafen', config.toggleDeafen);

    if (pttKeyCode == null && chords.isEmpty) {
      await stop();
      return checkStatus();
    }

    try {
      final result = await channel
          .invokeMapMethod<String, dynamic>('start', <String, Object?>{
            'pushToTalkKeyCode': pttKeyCode,
            'chords': chords,
          });
      if (result == null) {
        await stop();
        return const GlobalHotkeyStatus.unsupported();
      }
      final started = result['started'] as bool? ?? false;
      final permissionGranted = result['permissionGranted'] as bool? ?? false;
      final detail = result['detail'] as String?;

      if (!permissionGranted) {
        _isActive = false;
        _watchesPushToTalk = false;
        _watchesVoiceChords = false;
        _activeConfig = null;
        return GlobalHotkeyStatus(
          availability: GlobalHotkeyAvailability.permissionRequired,
          backend: GlobalHotkeyBackendKind.macos,
          detail:
              detail ??
              'Grant Input Monitoring permission in System Settings to use '
                  'voice hotkeys while another app is focused.',
        );
      }

      _isActive = started;
      _watchesPushToTalk =
          started && (result['watchesPushToTalk'] as bool? ?? false);
      _watchesVoiceChords =
          started && (result['watchesVoiceChords'] as bool? ?? false);
      _activeConfig = started ? config : null;

      return GlobalHotkeyStatus(
        availability: started
            ? GlobalHotkeyAvailability.available
            : GlobalHotkeyAvailability.unsupported,
        backend: GlobalHotkeyBackendKind.macos,
        detail: detail,
      );
    } on MissingPluginException {
      _isActive = false;
      _watchesPushToTalk = false;
      _watchesVoiceChords = false;
      _activeConfig = null;
      return const GlobalHotkeyStatus.unsupported(
        'Native macOS global hotkey support is unavailable in this build.',
      );
    } catch (e) {
      debugPrint('macOS global hotkeys start failed: $e');
      _isActive = false;
      _watchesPushToTalk = false;
      _watchesVoiceChords = false;
      _activeConfig = null;
      return const GlobalHotkeyStatus.unsupported();
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (_disposed) return false;
    try {
      return await channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('macOS requestPermission failed: $e');
      return false;
    }
  }

  @override
  Future<bool> openPermissionSettings() async {
    if (_disposed) return false;
    try {
      return await channel.invokeMethod<bool>('openPermissionSettings') ??
          false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('macOS openPermissionSettings failed: $e');
      return false;
    }
  }
}

/// Linux [GlobalHotkeyBackend] backed by `linux/global_hotkeys.cc`:
///  * **X11**: `XQueryKeymap` polling via dynamically loaded `libX11.so.6`.
///  * **Wayland**: `org.freedesktop.portal.GlobalShortcuts` XDG Desktop Portal
///    over D-Bus, with graceful degradation to focus-only shortcuts when the
///    compositor does not expose the GlobalShortcuts portal.
class LinuxGlobalHotkeyBackend extends _ChannelGlobalHotkeyBackend {
  LinuxGlobalHotkeyBackend({super.channel});

  GlobalHotkeyBackendKind _kind = GlobalHotkeyBackendKind.linuxX11;

  @override
  GlobalHotkeyBackendKind get kind => _kind;

  @override
  Future<GlobalHotkeyStatus> checkStatus() async {
    if (_disposed) return const GlobalHotkeyStatus.unsupported();
    try {
      final result = await channel.invokeMapMethod<String, dynamic>(
        'checkStatus',
      );
      if (result == null) {
        return const GlobalHotkeyStatus.unsupported(
          'Linux global hotkey channel returned no status.',
        );
      }
      final backend = _parseBackendKind(
        result['backend'],
        GlobalHotkeyBackendKind.noop,
      );
      _kind = backend;
      return GlobalHotkeyStatus(
        availability: _parseAvailability(result['availability']),
        backend: backend,
        detail: result['detail'] as String?,
      );
    } on MissingPluginException {
      _kind = GlobalHotkeyBackendKind.noop;
      return const GlobalHotkeyStatus.unsupported(
        'Native Linux global hotkey support is unavailable in this build.',
      );
    } catch (e) {
      debugPrint('Linux global hotkeys checkStatus failed: $e');
      _kind = GlobalHotkeyBackendKind.noop;
      return const GlobalHotkeyStatus.unsupported();
    }
  }

  @override
  Future<GlobalHotkeyStatus> start(GlobalHotkeyConfig config) async {
    if (_disposed) return const GlobalHotkeyStatus.unsupported();
    if (_isActive && _activeConfig == config) {
      return checkStatus();
    }
    if (config.isEmpty) {
      await stop();
      return checkStatus();
    }

    Map<String, Object?>? pttPayload;
    if (config.pushToTalkUsage != null) {
      final x11Code = linuxX11KeyCodeForHid(config.pushToTalkUsage!);
      final trigger = xdgKeysymForHid(config.pushToTalkUsage!);
      if (x11Code != null || trigger != null) {
        pttPayload = {
          'x11KeyCode': x11Code,
          'trigger': trigger,
          'description': 'Push to Talk (Daccord)',
        };
      }
    }

    final chords = <Map<String, Object?>>[];
    void addChord(String action, String description, GlobalHotkeyChord? chord) {
      if (chord == null || chord.isUnbound) return;
      final x11Code = linuxX11KeyCodeForHid(chord.usbHidUsage);
      final trigger = xdgShortcutTriggerFor(chord);
      if (x11Code == null && trigger == null) return;
      chords.add({
        'action': action,
        'x11KeyCode': x11Code,
        'control': chord.control,
        'shift': chord.shift,
        'alt': chord.alt,
        'meta': chord.meta,
        'trigger': trigger,
        'description': description,
      });
    }

    addChord('toggleMute', 'Toggle Mute (Daccord)', config.toggleMute);
    addChord('toggleDeafen', 'Toggle Deafen (Daccord)', config.toggleDeafen);

    if (pttPayload == null && chords.isEmpty) {
      await stop();
      return checkStatus();
    }

    try {
      final result = await channel
          .invokeMapMethod<String, dynamic>('start', <String, Object?>{
            'pushToTalk': pttPayload,
            'chords': chords,
          });
      if (result == null) {
        await stop();
        return const GlobalHotkeyStatus.unsupported();
      }

      final backend = _parseBackendKind(
        result['backend'],
        GlobalHotkeyBackendKind.noop,
      );
      _kind = backend;
      final availability = _parseAvailability(result['availability']);
      final started = result['started'] as bool? ?? false;

      _isActive = started;
      _watchesPushToTalk =
          started && (result['watchesPushToTalk'] as bool? ?? false);
      _watchesVoiceChords =
          started && (result['watchesVoiceChords'] as bool? ?? false);
      _activeConfig = started ? config : null;

      return GlobalHotkeyStatus(
        availability: availability,
        backend: backend,
        detail: result['detail'] as String?,
      );
    } on MissingPluginException {
      _isActive = false;
      _watchesPushToTalk = false;
      _watchesVoiceChords = false;
      _activeConfig = null;
      _kind = GlobalHotkeyBackendKind.noop;
      return const GlobalHotkeyStatus.unsupported(
        'Native Linux global hotkey support is unavailable in this build.',
      );
    } catch (e) {
      debugPrint('Linux global hotkeys start failed: $e');
      _isActive = false;
      _watchesPushToTalk = false;
      _watchesVoiceChords = false;
      _activeConfig = null;
      _kind = GlobalHotkeyBackendKind.noop;
      return const GlobalHotkeyStatus.unsupported();
    }
  }
}
