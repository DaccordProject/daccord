import 'dart:async';

import 'package:flutter/foundation.dart';

/// Voice actions that can be triggered by global (system-wide) hotkeys.
enum GlobalVoiceAction { pushToTalk, toggleMute, toggleDeafen }

/// Whether system-wide hotkeys are available right now on the current host.
enum GlobalHotkeyAvailability {
  /// Global hotkeys work even while another application has keyboard focus.
  available,

  /// The OS supports global hotkeys, but the user has not yet granted the
  /// required permission (macOS Input Monitoring).
  permissionRequired,

  /// Running on a Linux Wayland compositor that does not expose the
  /// `org.freedesktop.portal.GlobalShortcuts` XDG Desktop Portal interface.
  portalUnavailable,

  /// Platform does not support desktop global hotkeys (Web, iOS, Android,
  /// headless sessions, or tests without an injected backend).
  unsupported,
}

/// Which OS implementation backs [GlobalHotkeyBackend].
enum GlobalHotkeyBackendKind {
  windows,
  macos,
  linuxX11,
  linuxWaylandPortal,
  noop,
}

/// Snapshot of global hotkey availability and backend details for UI/logging.
@immutable
class GlobalHotkeyStatus {
  const GlobalHotkeyStatus({
    required this.availability,
    required this.backend,
    this.detail,
  });

  const GlobalHotkeyStatus.unsupported([String? detail])
    : this(
        availability: GlobalHotkeyAvailability.unsupported,
        backend: GlobalHotkeyBackendKind.noop,
        detail: detail,
      );

  final GlobalHotkeyAvailability availability;
  final GlobalHotkeyBackendKind backend;
  final String? detail;

  bool get isAvailable => availability == GlobalHotkeyAvailability.available;
  bool get needsPermission =>
      availability == GlobalHotkeyAvailability.permissionRequired;
  bool get isPortalUnavailable =>
      availability == GlobalHotkeyAvailability.portalUnavailable;
  bool get isDesktopCapable => backend != GlobalHotkeyBackendKind.noop;

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkeyStatus &&
      other.availability == availability &&
      other.backend == backend &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(availability, backend, detail);

  @override
  String toString() =>
      'GlobalHotkeyStatus(availability: $availability, backend: $backend, '
      'detail: $detail)';
}

/// A physical key plus exact modifier flags used for global/in-app voice
/// chords (Mute, Deafen).
///
/// Keyed by USB HID usage (`PhysicalKeyboardKey.usbHidUsage`) so the binding
/// stays on the same physical key across keyboard layouts. An [unbound] chord
/// has `usbHidUsage == 0`.
@immutable
class GlobalHotkeyChord {
  const GlobalHotkeyChord({
    required this.usbHidUsage,
    this.control = false,
    this.shift = false,
    this.alt = false,
    this.meta = false,
    required this.label,
  });

  /// Sentinel representing an explicitly cleared/disabled binding.
  const GlobalHotkeyChord.unbound()
    : usbHidUsage = 0,
      control = false,
      shift = false,
      alt = false,
      meta = false,
      label = '';

  final int usbHidUsage;
  final bool control;
  final bool shift;
  final bool alt;
  final bool meta;
  final String label;

  /// Whether this binding was explicitly cleared by the user.
  bool get isUnbound => usbHidUsage == 0;

  /// Whether at least one modifier key must be held with the main key.
  bool get hasModifiers => control || shift || alt || meta;

  /// True when the pressed modifier set matches this chord's modifiers
  /// exactly (no missing modifiers and no extra modifiers).
  bool matchesModifiers({
    required bool control,
    required bool shift,
    required bool alt,
    required bool meta,
  }) =>
      this.control == control &&
      this.shift == shift &&
      this.alt == alt &&
      this.meta == meta;

  /// Formats a human-readable shortcut label such as `Ctrl+Shift+M` or `⌘⇧M`.
  static String formatLabel({
    required String keyLabel,
    bool control = false,
    bool shift = false,
    bool alt = false,
    bool meta = false,
    bool macOS = false,
  }) {
    final trimmed = keyLabel.trim();
    final keyText = trimmed.isEmpty ? '?' : trimmed;
    if (macOS) {
      final buffer = StringBuffer();
      if (control) buffer.write('⌃');
      if (alt) buffer.write('⌥');
      if (shift) buffer.write('⇧');
      if (meta) buffer.write('⌘');
      buffer.write(keyText);
      return buffer.toString();
    }
    final parts = <String>[
      if (control) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (meta) 'Super',
      keyText,
    ];
    return parts.join('+');
  }

  Map<String, dynamic> toJson() => {
    'usbHidUsage': usbHidUsage,
    'control': control,
    'shift': shift,
    'alt': alt,
    'meta': meta,
    'label': label,
  };

  static GlobalHotkeyChord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final usage = (raw['usbHidUsage'] as num?)?.toInt();
    if (usage == null || usage < 0) return null;
    if (usage == 0) return const GlobalHotkeyChord.unbound();
    final label = (raw['label'] as String?)?.trim() ?? '';
    return GlobalHotkeyChord(
      usbHidUsage: usage,
      control: raw['control'] as bool? ?? false,
      shift: raw['shift'] as bool? ?? false,
      alt: raw['alt'] as bool? ?? false,
      meta: raw['meta'] as bool? ?? false,
      label: label.isEmpty ? '?' : label,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkeyChord &&
      other.usbHidUsage == usbHidUsage &&
      other.control == control &&
      other.shift == shift &&
      other.alt == alt &&
      other.meta == meta &&
      other.label == label;

  @override
  int get hashCode =>
      Object.hash(usbHidUsage, control, shift, alt, meta, label);

  @override
  String toString() =>
      'GlobalHotkeyChord(0x${usbHidUsage.toRadixString(16)}, '
      'ctrl: $control, shift: $shift, alt: $alt, meta: $meta, label: $label)';
}

/// Active global voice hotkey bindings requested for a voice call.
@immutable
class GlobalHotkeyConfig {
  const GlobalHotkeyConfig({
    this.pushToTalkUsage,
    this.pushToTalkLabel,
    this.toggleMute,
    this.toggleDeafen,
  });

  /// Physical USB HID usage for Push-to-Talk, or null when Push-to-Talk is off.
  final int? pushToTalkUsage;

  /// Human-readable label for Push-to-Talk (shown by Wayland portals).
  final String? pushToTalkLabel;

  /// Active chord for Toggle Mute, or null when unbound.
  final GlobalHotkeyChord? toggleMute;

  /// Active chord for Toggle Deafen, or null when unbound.
  final GlobalHotkeyChord? toggleDeafen;

  bool get isEmpty =>
      pushToTalkUsage == null && toggleMute == null && toggleDeafen == null;

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkeyConfig &&
      other.pushToTalkUsage == pushToTalkUsage &&
      other.pushToTalkLabel == pushToTalkLabel &&
      other.toggleMute == toggleMute &&
      other.toggleDeafen == toggleDeafen;

  @override
  int get hashCode =>
      Object.hash(pushToTalkUsage, pushToTalkLabel, toggleMute, toggleDeafen);
}

/// An event emitted by a [GlobalHotkeyBackend].
///
/// For [GlobalVoiceAction.pushToTalk], [pressed] transitions `true` on key down
/// and `false` on key release. For [GlobalVoiceAction.toggleMute] and
/// [GlobalVoiceAction.toggleDeafen], [pressed] is `true` once per chord press.
@immutable
class GlobalHotkeyEvent {
  const GlobalHotkeyEvent({required this.action, required this.pressed});

  final GlobalVoiceAction action;
  final bool pressed;

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkeyEvent &&
      other.action == action &&
      other.pressed == pressed;

  @override
  int get hashCode => Object.hash(action, pressed);

  @override
  String toString() => 'GlobalHotkeyEvent($action, pressed: $pressed)';
}

/// Unified cross-platform interface for system-wide voice hotkeys.
///
/// Implementations exist for:
///  * Windows (`GetAsyncKeyState` polling via Win32 FFI),
///  * macOS (`CGEventTap` / `NSEvent` global monitor + Input Monitoring check),
///  * Linux (X11 `XQueryKeymap` + Wayland `org.freedesktop.portal.GlobalShortcuts`),
///  * Web / iOS / Android ([NoopGlobalHotkeyBackend]).
///
/// Backends only watch keys between [start] and [stop] (i.e. during active
/// voice sessions) and must release all OS handles on [stop] and [dispose].
abstract class GlobalHotkeyBackend {
  GlobalHotkeyBackendKind get kind;

  /// Whether a native watcher/session is currently running.
  bool get isActive;

  /// Whether Push-to-Talk is currently handled system-wide by this backend.
  /// When false, the in-app keyboard hook provides focus-only fallback.
  bool get watchesPushToTalk;

  /// Whether Mute/Deafen chords are currently handled system-wide by this
  /// backend. When false, the in-app keyboard hook provides focus-only
  /// fallback.
  bool get watchesVoiceChords;

  /// Broadcast stream of system-wide hotkey events while active.
  Stream<GlobalHotkeyEvent> get events;

  /// Probes OS capability and permission state without starting any watcher.
  Future<GlobalHotkeyStatus> checkStatus();

  /// Starts (or updates) global hotkey monitoring for [config].
  ///
  /// Returns the effective status; when unavailable or denied, the backend
  /// remains inactive so the caller degrades gracefully to focus-only
  /// shortcuts.
  Future<GlobalHotkeyStatus> start(GlobalHotkeyConfig config);

  /// Stops all system-wide monitoring and releases OS hooks/timers/sessions.
  Future<void> stop();

  /// Prompts the OS permission dialog where applicable (macOS Input
  /// Monitoring). Returns whether permission is currently granted.
  Future<bool> requestPermission() async => false;

  /// Opens the relevant OS permission settings pane where applicable (macOS
  /// *System Settings → Privacy & Security → Input Monitoring*).
  Future<bool> openPermissionSettings() async => false;

  /// Stops watching and closes internal resources permanently.
  Future<void> dispose();
}

/// Clean no-op backend for Web, iOS, Android, and headless/test environments.
class NoopGlobalHotkeyBackend extends GlobalHotkeyBackend {
  NoopGlobalHotkeyBackend({String? detail}) : _detail = detail;

  final String? _detail;
  final _events = StreamController<GlobalHotkeyEvent>.broadcast();

  @override
  GlobalHotkeyBackendKind get kind => GlobalHotkeyBackendKind.noop;

  @override
  bool get isActive => false;

  @override
  bool get watchesPushToTalk => false;

  @override
  bool get watchesVoiceChords => false;

  @override
  Stream<GlobalHotkeyEvent> get events => _events.stream;

  @override
  Future<GlobalHotkeyStatus> checkStatus() async =>
      GlobalHotkeyStatus.unsupported(_detail);

  @override
  Future<GlobalHotkeyStatus> start(GlobalHotkeyConfig config) async =>
      GlobalHotkeyStatus.unsupported(_detail);

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}
