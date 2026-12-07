import 'dart:async';

import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/features/voice/services/windows_key_probe.dart';
import 'package:flutter/foundation.dart';

/// Windows implementation of [GlobalHotkeyBackend] backed by Win32
/// `GetAsyncKeyState` polling during active voice calls.
///
/// Works out of the box on Windows without extra OS permissions, supporting
/// key-down/key-up transitions for Push-to-Talk and exact-modifier chord
/// triggers for Mute and Deafen.
class WindowsGlobalHotkeyBackend extends GlobalHotkeyBackend {
  WindowsGlobalHotkeyBackend({
    bool Function(int virtualKey)? isDown,
    int? Function(int usbHidUsage)? virtualKeyFor,
    bool? supported,
    this.interval = const Duration(milliseconds: 15),
  }) : _isDown = isDown ?? isWindowsVirtualKeyDown,
       _virtualKeyFor = virtualKeyFor ?? windowsVirtualKeyForHid,
       _supported = supported ?? windowsGlobalHotkeysSupported;

  /// Windows virtual keys for modifier state checks.
  static const int vkShift = 0x10;
  static const int vkControl = 0x11;
  static const int vkMenu = 0x12; // Alt
  static const int vkLWin = 0x5B;
  static const int vkRWin = 0x5C;

  final bool Function(int virtualKey) _isDown;
  final int? Function(int usbHidUsage) _virtualKeyFor;
  final bool _supported;

  /// Sampling interval while a voice call is active.
  final Duration interval;

  final _events = StreamController<GlobalHotkeyEvent>.broadcast();

  Timer? _timer;
  GlobalHotkeyConfig? _activeConfig;
  int? _pttVk;
  bool _pttDown = false;
  final Map<GlobalVoiceAction, (int vk, GlobalHotkeyChord chord)> _chords = {};
  final Set<GlobalVoiceAction> _heldChords = {};
  bool _disposed = false;

  @override
  GlobalHotkeyBackendKind get kind => GlobalHotkeyBackendKind.windows;

  @override
  bool get isActive => _timer != null;

  @override
  bool get watchesPushToTalk => _timer != null && _pttVk != null;

  @override
  bool get watchesVoiceChords => _timer != null && _chords.isNotEmpty;

  @override
  Stream<GlobalHotkeyEvent> get events => _events.stream;

  @override
  Future<GlobalHotkeyStatus> checkStatus() async {
    if (!_supported) {
      return const GlobalHotkeyStatus.unsupported(
        'Windows global hotkeys are unavailable in this environment.',
      );
    }
    return const GlobalHotkeyStatus(
      availability: GlobalHotkeyAvailability.available,
      backend: GlobalHotkeyBackendKind.windows,
    );
  }

  @override
  Future<GlobalHotkeyStatus> start(GlobalHotkeyConfig config) async {
    if (_disposed || !_supported) {
      await stop();
      return checkStatus();
    }
    if (isActive && _activeConfig == config) {
      return checkStatus();
    }

    await stop();
    if (config.isEmpty) {
      return checkStatus();
    }

    int? pttVk;
    if (config.pushToTalkUsage != null) {
      pttVk = _virtualKeyFor(config.pushToTalkUsage!);
    }

    final resolvedChords =
        <GlobalVoiceAction, (int vk, GlobalHotkeyChord chord)>{};
    void addChord(GlobalVoiceAction action, GlobalHotkeyChord? chord) {
      if (chord == null || chord.isUnbound) return;
      final vk = _virtualKeyFor(chord.usbHidUsage);
      if (vk != null) {
        resolvedChords[action] = (vk, chord);
      }
    }

    addChord(GlobalVoiceAction.toggleMute, config.toggleMute);
    addChord(GlobalVoiceAction.toggleDeafen, config.toggleDeafen);

    if (pttVk == null && resolvedChords.isEmpty) {
      return checkStatus();
    }

    _activeConfig = config;
    _pttVk = pttVk;
    _pttDown = false;
    _chords
      ..clear()
      ..addAll(resolvedChords);
    _heldChords.clear();

    _timer = Timer.periodic(interval, (_) => _poll());
    return checkStatus();
  }

  /// Runs a single polling sample immediately. Exposed for deterministic unit
  /// tests without relying on wall-clock timing or `testWidgets` fake-async
  /// periodic timers.
  @visibleForTesting
  void pollNow() => _poll();

  void _poll() {
    if (_disposed || _events.isClosed) return;

    final pttVk = _pttVk;
    if (pttVk != null) {
      final down = _isDown(pttVk);
      if (down != _pttDown) {
        _pttDown = down;
        _events.add(
          GlobalHotkeyEvent(action: GlobalVoiceAction.pushToTalk, pressed: down),
        );
      }
    }

    if (_chords.isNotEmpty) {
      final control = _isDown(vkControl);
      final shift = _isDown(vkShift);
      final alt = _isDown(vkMenu);
      final meta = _isDown(vkLWin) || _isDown(vkRWin);

      for (final entry in _chords.entries) {
        final action = entry.key;
        final (vk, chord) = entry.value;
        final down =
            _isDown(vk) &&
            chord.matchesModifiers(
              control: control,
              shift: shift,
              alt: alt,
              meta: meta,
            );
        if (!down) {
          _heldChords.remove(action);
        } else if (_heldChords.add(action)) {
          _events.add(GlobalHotkeyEvent(action: action, pressed: true));
        }
      }
    }
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _activeConfig = null;
    _pttVk = null;
    _pttDown = false;
    _chords.clear();
    _heldChords.clear();
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await stop();
    if (!_events.isClosed) {
      await _events.close();
    }
  }
}
