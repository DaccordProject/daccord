import 'dart:async';

import 'package:bonfire/features/settings/controllers/settings.dart';
import 'package:bonfire/features/voice/controllers/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:universal_platform/universal_platform.dart';
import 'package:window_manager/window_manager.dart';

part 'desktop_tray.g.dart';

/// Method channel exposed by the Linux desktop runner to probe whether the
/// active desktop environment provides a system tray host (StatusNotifierWatcher)
/// before we intercept window close events.
const MethodChannel desktopTrayChannel = MethodChannel(
  'com.daccord.app/desktop_tray',
);

/// Asset paths for desktop tray / menu bar icons.
const String kWindowsTrayIconAsset = 'assets/images/tray.ico';
const String kMacOsTrayIconAsset = 'assets/images/tray_template.png';
const String kLinuxTrayIconAsset = 'assets/images/tray.png';

/// Menu item keys handled by [DesktopTrayService].
const String trayMenuOpenKey = 'open';
const String trayMenuVoiceMuteKey = 'voice_mute';
const String trayMenuVoiceDeafenKey = 'voice_deafen';
const String trayMenuVoiceDisconnectKey = 'voice_disconnect';
const String trayMenuQuitKey = 'quit';

/// Desktop platforms capable of hosting a system tray / menu bar status item.
enum DesktopTrayPlatform { windows, macos, linux, unsupported }

/// Resolves the current runtime platform for tray support.
DesktopTrayPlatform currentDesktopTrayPlatform() {
  if (kIsWeb || UniversalPlatform.isWeb) {
    return DesktopTrayPlatform.unsupported;
  }
  if (UniversalPlatform.isWindows) return DesktopTrayPlatform.windows;
  if (UniversalPlatform.isMacOS) return DesktopTrayPlatform.macos;
  if (UniversalPlatform.isLinux) return DesktopTrayPlatform.linux;
  return DesktopTrayPlatform.unsupported;
}

/// Test override for [isDesktopTraySupported] so widget tests can verify both
/// desktop and non-desktop (mobile/web) settings visibility.
@visibleForTesting
bool? debugDesktopTraySupported;

/// Whether the current platform exposes desktop system tray / menu bar
/// controls and the "Close to system tray" setting.
bool get isDesktopTraySupported =>
    debugDesktopTraySupported ??
    (currentDesktopTrayPlatform() != DesktopTrayPlatform.unsupported);

/// Returns the tray icon asset path for [platform], or `null` when unsupported.
String? trayIconAssetFor(DesktopTrayPlatform platform) => switch (platform) {
  DesktopTrayPlatform.windows => kWindowsTrayIconAsset,
  DesktopTrayPlatform.macos => kMacOsTrayIconAsset,
  DesktopTrayPlatform.linux => kLinuxTrayIconAsset,
  DesktopTrayPlatform.unsupported => null,
};

/// Whether the tray icon on [platform] should be marked as a monochrome
/// template image so the OS tints it automatically (macOS light/dark menu bar).
bool trayIconIsTemplateFor(DesktopTrayPlatform platform) =>
    platform == DesktopTrayPlatform.macos;

/// Voice call snapshot mirrored into the tray context menu's quick toggles.
@immutable
class DesktopTrayVoiceState {
  const DesktopTrayVoiceState({
    this.isConnected = false,
    this.selfMute = false,
    this.selfDeaf = false,
  });

  final bool isConnected;
  final bool selfMute;
  final bool selfDeaf;

  @override
  bool operator ==(Object other) =>
      other is DesktopTrayVoiceState &&
      other.isConnected == isConnected &&
      other.selfMute == selfMute &&
      other.selfDeaf == selfDeaf;

  @override
  int get hashCode => Object.hash(isConnected, selfMute, selfDeaf);
}

/// Builds the tray / menu bar context menu for the current [voice] state.
Menu buildDesktopTrayMenu(DesktopTrayVoiceState voice) {
  return Menu(
    items: [
      MenuItem(key: trayMenuOpenKey, label: 'Open Daccord'),
      if (voice.isConnected) ...[
        MenuItem.separator(),
        MenuItem.checkbox(
          key: trayMenuVoiceMuteKey,
          label: 'Mute',
          checked: voice.selfMute,
        ),
        MenuItem.checkbox(
          key: trayMenuVoiceDeafenKey,
          label: 'Deafen',
          checked: voice.selfDeaf,
        ),
        MenuItem(key: trayMenuVoiceDisconnectKey, label: 'Disconnect Voice'),
      ],
      MenuItem.separator(),
      MenuItem(key: trayMenuQuitKey, label: 'Quit Daccord'),
    ],
  );
}

/// Abstraction over `tray_manager` (and the Linux tray host probe) for testing.
abstract class DesktopTrayDriver {
  Future<bool> isHostAvailable(DesktopTrayPlatform platform);
  Future<void> setIcon(String iconPath, {bool isTemplate = false});
  Future<void> setToolTip(String toolTip);
  Future<void> setContextMenu(Menu menu);
  Future<void> popUpContextMenu();
  Future<void> destroy();
  void addListener(TrayListener listener);
  void removeListener(TrayListener listener);
}

/// Abstraction over `window_manager` for testing.
abstract class DesktopWindowDriver {
  Future<void> show();
  Future<void> hide();
  Future<bool> isMinimized();
  Future<void> restore();
  Future<void> focus();
  Future<void> setPreventClose(bool preventClose);
  Future<void> close();
  Future<void> destroy();
  void addListener(WindowListener listener);
  void removeListener(WindowListener listener);
}

class _PluginTrayDriver implements DesktopTrayDriver {
  const _PluginTrayDriver();

  @override
  Future<bool> isHostAvailable(DesktopTrayPlatform platform) async {
    if (platform == DesktopTrayPlatform.unsupported) return false;
    if (platform != DesktopTrayPlatform.linux) return true;
    try {
      final available = await desktopTrayChannel.invokeMethod<bool>(
        'isTrayHostAvailable',
      );
      return available ?? false;
    } on MissingPluginException {
      // Runner predates the tray-host probe (e.g. a stale incremental build);
      // let tray_manager attempt setup and fall back cleanly if it throws.
      return true;
    } catch (e) {
      debugPrint('Desktop tray host probe failed: $e');
      return false;
    }
  }

  @override
  Future<void> setIcon(String iconPath, {bool isTemplate = false}) =>
      trayManager.setIcon(iconPath, isTemplate: isTemplate);

  @override
  Future<void> setToolTip(String toolTip) => trayManager.setToolTip(toolTip);

  @override
  Future<void> setContextMenu(Menu menu) => trayManager.setContextMenu(menu);

  @override
  Future<void> popUpContextMenu() => trayManager.popUpContextMenu();

  @override
  Future<void> destroy() => trayManager.destroy();

  @override
  void addListener(TrayListener listener) => trayManager.addListener(listener);

  @override
  void removeListener(TrayListener listener) =>
      trayManager.removeListener(listener);
}

class _PluginWindowDriver implements DesktopWindowDriver {
  const _PluginWindowDriver();

  @override
  Future<void> show() => windowManager.show();

  @override
  Future<void> hide() => windowManager.hide();

  @override
  Future<bool> isMinimized() => windowManager.isMinimized();

  @override
  Future<void> restore() => windowManager.restore();

  @override
  Future<void> focus() => windowManager.focus();

  @override
  Future<void> setPreventClose(bool preventClose) =>
      windowManager.setPreventClose(preventClose);

  @override
  Future<void> close() => windowManager.close();

  @override
  Future<void> destroy() => windowManager.destroy();

  @override
  void addListener(WindowListener listener) =>
      windowManager.addListener(listener);

  @override
  void removeListener(WindowListener listener) =>
      windowManager.removeListener(listener);
}

/// Manages the desktop system tray / macOS menu bar status item, close-to-tray
/// interception, voice quick-toggles, and graceful fallback when no tray host
/// is available (e.g. Linux environments without StatusNotifierWatcher).
class DesktopTrayService {
  DesktopTrayService({
    DesktopTrayPlatform? platform,
    DesktopTrayDriver? trayDriver,
    DesktopWindowDriver? windowDriver,
  }) : _platformOverride = platform,
       _tray = trayDriver ?? const _PluginTrayDriver(),
       _window = windowDriver ?? const _PluginWindowDriver();

  final DesktopTrayPlatform? _platformOverride;
  final DesktopTrayDriver _tray;
  final DesktopWindowDriver _window;

  _TrayAndWindowListener? _listener;
  Future<bool>? _setupFuture;
  bool _active = false;
  bool _quitting = false;
  DesktopTrayVoiceState _voiceState = const DesktopTrayVoiceState();

  /// Whether closing the window hides it to the tray instead of exiting.
  /// Kept in sync with `AccordSettings.closeToTray` by [DesktopTrayController].
  bool closeToTray = true;

  /// Optional voice quick-toggle callbacks wired by [DesktopTrayController].
  VoidCallback? onToggleMute;
  VoidCallback? onToggleDeafen;
  VoidCallback? onDisconnectVoice;

  /// Effective desktop platform for this service instance.
  DesktopTrayPlatform get platform =>
      _platformOverride ?? currentDesktopTrayPlatform();

  /// Whether the tray icon is currently active and close-to-tray interception
  /// is safe to use. Always `false` on mobile/web or when tray init fails.
  bool get isActive => _active;

  /// Current voice state reflected in the tray context menu.
  DesktopTrayVoiceState get voiceState => _voiceState;

  /// Initializes the system tray / menu bar status item.
  ///
  /// Returns `true` when the tray is active, or `false` on unsupported
  /// platforms or when no tray host is available / initialization fails.
  /// On failure, `preventClose` is never left enabled so the user can never be
  /// stranded with an unreachable hidden window.
  Future<bool> setup() {
    if (_active) return Future<bool>.value(true);
    return _setupFuture ??= _setupInternal();
  }

  Future<bool> _setupInternal() async {
    final target = platform;
    final iconAsset = trayIconAssetFor(target);
    if (iconAsset == null) {
      _setupFuture = null;
      return false;
    }

    try {
      final hostAvailable = await _tray.isHostAvailable(target);
      if (!hostAvailable) {
        _setupFuture = null;
        return false;
      }

      await _tray.setIcon(
        iconAsset,
        isTemplate: trayIconIsTemplateFor(target),
      );
      if (target != DesktopTrayPlatform.linux) {
        await _tray.setToolTip('Daccord');
      }
      await _tray.setContextMenu(buildDesktopTrayMenu(_voiceState));

      final listener = _TrayAndWindowListener(this);
      _listener = listener;
      _tray.addListener(listener);
      _window.addListener(listener);
      await _window.setPreventClose(true);

      _active = true;
      _quitting = false;
      return true;
    } catch (e, st) {
      debugPrint(
        'setupDesktopTray failed; falling back to normal close: $e\n$st',
      );
      await _rollbackAfterFailure();
      _setupFuture = null;
      return false;
    }
  }

  Future<void> _rollbackAfterFailure() async {
    _active = false;
    final listener = _listener;
    _listener = null;
    if (listener != null) {
      try {
        _tray.removeListener(listener);
      } catch (_) {}
      try {
        _window.removeListener(listener);
      } catch (_) {}
    }
    try {
      await _tray.destroy();
    } catch (_) {}
    try {
      await _window.setPreventClose(false);
    } catch (_) {}
  }

  /// Updates the voice quick-toggles in the tray context menu whenever the
  /// local voice connection or mute/deafen state changes.
  Future<void> updateVoiceState(DesktopTrayVoiceState next) async {
    if (_voiceState == next) return;
    _voiceState = next;
    if (!_active || _quitting) return;
    try {
      await _tray.setContextMenu(buildDesktopTrayMenu(_voiceState));
    } catch (e) {
      debugPrint('Updating desktop tray menu failed: $e');
    }
  }

  /// Restores and focuses the main desktop window (e.g. from tray click,
  /// "Open Daccord", or an incoming `daccord://` deep link). No-op off desktop.
  Future<void> restoreWindow() async {
    if (platform == DesktopTrayPlatform.unsupported) return;
    try {
      await _window.show();
      if (await _window.isMinimized()) {
        await _window.restore();
      }
      await _window.focus();
    } on MissingPluginException {
      // Tests or unsupported runner without window_manager registered.
    } catch (e) {
      debugPrint('Restoring desktop window failed: $e');
    }
  }

  /// Cleanly destroys the tray icon, releases `preventClose`, and exits.
  Future<void> quit() async {
    if (platform == DesktopTrayPlatform.unsupported) return;
    if (_quitting) return;
    _quitting = true;

    final wasActive = _active;
    _active = false;
    _setupFuture = null;

    final listener = _listener;
    _listener = null;
    if (listener != null) {
      try {
        _tray.removeListener(listener);
      } catch (_) {}
      try {
        _window.removeListener(listener);
      } catch (_) {}
    }

    if (wasActive) {
      try {
        await _tray.destroy();
      } catch (_) {}
    }

    try {
      await _window.setPreventClose(false);
    } catch (_) {}

    try {
      if (platform == DesktopTrayPlatform.macos) {
        // On macOS, `windowManager.destroy()` invokes `NSApp.terminate(nil)`,
        // performing a real quit even if the window is currently hidden.
        await _window.destroy();
      } else {
        await _window.close();
      }
    } catch (e) {
      debugPrint('Quitting desktop window failed: $e');
    }
  }

  /// Handles left-click on the tray / menu bar icon.
  Future<void> handleTrayIconMouseDown() async {
    if (platform == DesktopTrayPlatform.macos) {
      // macOS menu bar convention: left-click opens the status menu dropdown
      // (Dock icon click restores the window directly).
      try {
        await _tray.popUpContextMenu();
      } catch (e) {
        debugPrint('Opening macOS menu bar menu failed: $e');
      }
      return;
    }
    await restoreWindow();
  }

  /// Handles right-click on the tray / menu bar icon.
  Future<void> handleTrayIconRightMouseDown() async {
    try {
      await _tray.popUpContextMenu();
    } catch (e) {
      debugPrint('Opening desktop tray menu failed: $e');
    }
  }

  /// Dispatches a clicked tray context menu item.
  Future<void> handleTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case trayMenuOpenKey:
        await restoreWindow();
      case trayMenuVoiceMuteKey:
        onToggleMute?.call();
      case trayMenuVoiceDeafenKey:
        onToggleDeafen?.call();
      case trayMenuVoiceDisconnectKey:
        onDisconnectVoice?.call();
      case trayMenuQuitKey:
        await quit();
    }
  }

  /// Handles the window close button (or `Cmd+W` on macOS).
  ///
  /// When the tray is active and [closeToTray] is enabled, hides the window
  /// instead of exiting. Otherwise performs a clean quit.
  Future<void> handleWindowClose() async {
    if (_active && closeToTray) {
      try {
        await _window.hide();
        return;
      } catch (e) {
        debugPrint('Hiding window to tray failed; quitting instead: $e');
      }
    }
    await quit();
  }
}

class _TrayAndWindowListener with TrayListener, WindowListener {
  _TrayAndWindowListener(this._service);

  final DesktopTrayService _service;

  @override
  void onTrayIconMouseDown() => unawaited(_service.handleTrayIconMouseDown());

  @override
  void onTrayIconRightMouseDown() =>
      unawaited(_service.handleTrayIconRightMouseDown());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) =>
      unawaited(_service.handleTrayMenuItemClick(menuItem));

  @override
  void onWindowClose() => unawaited(_service.handleWindowClose());
}

/// Process-wide desktop tray service instance.
final DesktopTrayService desktopTrayService = DesktopTrayService();

/// Initializes the desktop system tray / menu bar status item (no-op on
/// iOS, Android, and Web). Call after `setupDesktopWindow`.
Future<bool> setupDesktopTray() => desktopTrayService.setup();

/// Brings a tray-hidden or minimized desktop window back to the foreground.
/// Clean no-op on iOS, Android, and Web.
Future<void> restoreDesktopWindow() => desktopTrayService.restoreWindow();

/// Keeps [desktopTrayService] synchronized with `AccordSettings.closeToTray`
/// and the active [VoiceConnection] so close-to-tray behavior and voice
/// quick-toggles stay live across settings edits and profile switches.
/// Kept alive by a `ref.watch` in `MainWindow`.
@Riverpod(keepAlive: true)
class DesktopTrayController extends _$DesktopTrayController {
  @override
  void build() {
    if (!isDesktopTraySupported) return;

    final closeToTray = ref.watch(
      settingsControllerProvider.select((s) => s.closeToTray),
    );
    final voice = ref.watch(
      voiceControllerProvider.select(
        (v) => DesktopTrayVoiceState(
          isConnected: v.isConnected,
          selfMute: v.selfMute,
          selfDeaf: v.selfDeaf,
        ),
      ),
    );

    desktopTrayService
      ..closeToTray = closeToTray
      ..onToggleMute = _toggleMute
      ..onToggleDeafen = _toggleDeafen
      ..onDisconnectVoice = _disconnectVoice;
    unawaited(desktopTrayService.updateVoiceState(voice));
  }

  void _toggleMute() {
    if (!ref.mounted) return;
    ref.read(voiceControllerProvider.notifier).toggleMute();
  }

  void _toggleDeafen() {
    if (!ref.mounted) return;
    ref.read(voiceControllerProvider.notifier).toggleDeafen();
  }

  void _disconnectVoice() {
    if (!ref.mounted) return;
    unawaited(ref.read(voiceControllerProvider.notifier).leave());
  }
}
