import 'package:bonfire/shared/services/desktop_tray.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

class _FakeTrayDriver implements DesktopTrayDriver {
  bool hostAvailable = true;
  Object? setIconError;
  Object? setContextMenuError;

  String? iconPath;
  bool? iconIsTemplate;
  String? toolTip;
  final List<Menu> menus = [];
  int popUpCalls = 0;
  int destroyCalls = 0;
  final List<TrayListener> listeners = [];

  @override
  Future<bool> isHostAvailable(DesktopTrayPlatform platform) async =>
      hostAvailable;

  @override
  Future<void> setIcon(String iconPath, {bool isTemplate = false}) async {
    if (setIconError != null) throw setIconError!;
    this.iconPath = iconPath;
    iconIsTemplate = isTemplate;
  }

  @override
  Future<void> setToolTip(String toolTip) async {
    this.toolTip = toolTip;
  }

  @override
  Future<void> setContextMenu(Menu menu) async {
    if (setContextMenuError != null) throw setContextMenuError!;
    menus.add(menu);
  }

  @override
  Future<void> popUpContextMenu() async {
    popUpCalls++;
  }

  @override
  Future<void> destroy() async {
    destroyCalls++;
  }

  @override
  void addListener(TrayListener listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(TrayListener listener) {
    listeners.remove(listener);
  }
}

class _FakeWindowDriver implements DesktopWindowDriver {
  bool minimized = false;
  bool preventClose = false;
  final List<bool> preventCloseHistory = [];
  int showCalls = 0;
  int hideCalls = 0;
  int restoreCalls = 0;
  int focusCalls = 0;
  int closeCalls = 0;
  int destroyCalls = 0;
  final List<WindowListener> listeners = [];

  @override
  Future<void> show() async {
    showCalls++;
  }

  @override
  Future<void> hide() async {
    hideCalls++;
  }

  @override
  Future<bool> isMinimized() async => minimized;

  @override
  Future<void> restore() async {
    restoreCalls++;
    minimized = false;
  }

  @override
  Future<void> focus() async {
    focusCalls++;
  }

  @override
  Future<void> setPreventClose(bool preventClose) async {
    this.preventClose = preventClose;
    preventCloseHistory.add(preventClose);
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }

  @override
  Future<void> destroy() async {
    destroyCalls++;
  }

  @override
  void addListener(WindowListener listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(WindowListener listener) {
    listeners.remove(listener);
  }
}

void main() {
  group('platform icon & template helpers', () {
    test('selects the right icon asset and template flag per platform', () {
      expect(
        trayIconAssetFor(DesktopTrayPlatform.windows),
        kWindowsTrayIconAsset,
      );
      expect(trayIconIsTemplateFor(DesktopTrayPlatform.windows), isFalse);

      expect(trayIconAssetFor(DesktopTrayPlatform.macos), kMacOsTrayIconAsset);
      expect(trayIconIsTemplateFor(DesktopTrayPlatform.macos), isTrue);

      expect(trayIconAssetFor(DesktopTrayPlatform.linux), kLinuxTrayIconAsset);
      expect(trayIconIsTemplateFor(DesktopTrayPlatform.linux), isFalse);

      expect(trayIconAssetFor(DesktopTrayPlatform.unsupported), isNull);
      expect(trayIconIsTemplateFor(DesktopTrayPlatform.unsupported), isFalse);
    });
  });

  group('buildDesktopTrayMenu', () {
    test('builds Open and Quit when not in a voice call', () {
      final menu = buildDesktopTrayMenu(const DesktopTrayVoiceState());
      final items = menu.items!;

      expect(items.length, 3);
      expect(items[0].key, trayMenuOpenKey);
      expect(items[0].label, 'Open Daccord');
      expect(items[1].type, 'separator');
      expect(items[2].key, trayMenuQuitKey);
      expect(items[2].label, 'Quit Daccord');
    });

    test('includes voice quick-toggles when connected to voice', () {
      final menu = buildDesktopTrayMenu(
        const DesktopTrayVoiceState(
          isConnected: true,
          selfMute: true,
          selfDeaf: false,
        ),
      );
      final items = menu.items!;

      expect(items.length, 7);
      expect(items[0].key, trayMenuOpenKey);
      expect(items[1].type, 'separator');
      expect(items[2].key, trayMenuVoiceMuteKey);
      expect(items[2].type, 'checkbox');
      expect(items[2].label, 'Mute');
      expect(items[2].checked, isTrue);
      expect(items[3].key, trayMenuVoiceDeafenKey);
      expect(items[3].type, 'checkbox');
      expect(items[3].label, 'Deafen');
      expect(items[3].checked, isFalse);
      expect(items[4].key, trayMenuVoiceDisconnectKey);
      expect(items[4].label, 'Disconnect Voice');
      expect(items[5].type, 'separator');
      expect(items[6].key, trayMenuQuitKey);
    });
  });

  group('Windows tray behavior', () {
    test('uses .ico, tooltip, left-click restores, right-click opens menu', () async {
      final tray = _FakeTrayDriver();
      final window = _FakeWindowDriver()..minimized = true;
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.windows,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isTrue);
      expect(service.isActive, isTrue);
      expect(tray.iconPath, kWindowsTrayIconAsset);
      expect(tray.iconIsTemplate, isFalse);
      expect(tray.toolTip, 'Daccord');
      expect(window.preventClose, isTrue);

      // Left click restores & focuses a minimized/hidden window.
      await service.handleTrayIconMouseDown();
      expect(window.showCalls, 1);
      expect(window.restoreCalls, 1);
      expect(window.focusCalls, 1);

      // Right click opens the context menu.
      await service.handleTrayIconRightMouseDown();
      expect(tray.popUpCalls, 1);

      // Window close hides when closeToTray is enabled.
      await service.handleWindowClose();
      expect(window.hideCalls, 1);
      expect(window.closeCalls, 0);

      // Disabling closeToTray makes window close quit cleanly.
      service.closeToTray = false;
      await service.handleWindowClose();
      expect(tray.destroyCalls, 1);
      expect(window.preventClose, isFalse);
      expect(window.closeCalls, 1);
      expect(window.destroyCalls, 0);
      expect(service.isActive, isFalse);
    });
  });

  group('macOS menu bar behavior', () {
    test('uses monochrome template icon, opens menu on click, terminates on Quit', () async {
      final tray = _FakeTrayDriver();
      final window = _FakeWindowDriver();
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.macos,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isTrue);
      expect(tray.iconPath, kMacOsTrayIconAsset);
      expect(tray.iconIsTemplate, isTrue);
      expect(tray.toolTip, 'Daccord');
      expect(window.preventClose, isTrue);

      // macOS menu bar convention: left click opens the menu dropdown.
      await service.handleTrayIconMouseDown();
      expect(tray.popUpCalls, 1);
      expect(window.showCalls, 0);

      // Red close button hides to menu bar when closeToTray is enabled.
      await service.handleWindowClose();
      expect(window.hideCalls, 1);
      expect(window.destroyCalls, 0);

      // Clicking Open Daccord in the menu brings the hidden window back.
      await service.handleTrayMenuItemClick(
        MenuItem(key: trayMenuOpenKey, label: 'Open Daccord'),
      );
      expect(window.showCalls, 1);
      expect(window.focusCalls, 1);

      // Clicking Quit Daccord destroys tray, clears preventClose, and calls
      // window.destroy() (NSApp.terminate) so macOS quits even when hidden.
      await service.handleTrayMenuItemClick(
        MenuItem(key: trayMenuQuitKey, label: 'Quit Daccord'),
      );
      expect(tray.destroyCalls, 1);
      expect(window.preventClose, isFalse);
      expect(window.destroyCalls, 1);
      expect(window.closeCalls, 0);
      expect(service.isActive, isFalse);
    });
  });

  group('Linux tray & graceful fallback', () {
    test('uses .png without setToolTip when a StatusNotifier host exists', () async {
      final tray = _FakeTrayDriver()..hostAvailable = true;
      final window = _FakeWindowDriver();
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.linux,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isTrue);
      expect(service.isActive, isTrue);
      expect(tray.iconPath, kLinuxTrayIconAsset);
      expect(tray.iconIsTemplate, isFalse);
      expect(tray.toolTip, isNull);
      expect(window.preventClose, isTrue);
    });

    test('falls back cleanly to normal close when no Linux tray host exists', () async {
      final tray = _FakeTrayDriver()..hostAvailable = false;
      final window = _FakeWindowDriver();
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.linux,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isFalse);
      expect(service.isActive, isFalse);
      expect(tray.iconPath, isNull);
      expect(tray.menus, isEmpty);
      expect(window.preventCloseHistory, isEmpty);

      // Closing never hides the window when no tray exists.
      await service.handleWindowClose();
      expect(window.hideCalls, 0);
      expect(window.closeCalls, 1);
    });

    test('rolls back and falls back to normal close if tray init throws', () async {
      final tray = _FakeTrayDriver()
        ..hostAvailable = true
        ..setIconError = StateError('AppIndicator unavailable');
      final window = _FakeWindowDriver();
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.linux,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isFalse);
      expect(service.isActive, isFalse);
      expect(window.preventClose, isFalse);
      expect(tray.listeners, isEmpty);
      expect(window.listeners, isEmpty);

      await service.handleWindowClose();
      expect(window.hideCalls, 0);
      expect(window.closeCalls, 1);
    });
  });

  group('voice quick-toggles & menu updates', () {
    test('refreshes menu on voice state changes and dispatches actions', () async {
      final tray = _FakeTrayDriver();
      final window = _FakeWindowDriver();
      var muteClicks = 0;
      var deafenClicks = 0;
      var disconnectClicks = 0;

      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.windows,
        trayDriver: tray,
        windowDriver: window,
      )
        ..onToggleMute = () {
          muteClicks++;
        }
        ..onToggleDeafen = () {
          deafenClicks++;
        }
        ..onDisconnectVoice = () {
          disconnectClicks++;
        };

      await service.setup();
      expect(tray.menus.length, 1);

      // Identical state does not push a redundant menu update.
      await service.updateVoiceState(const DesktopTrayVoiceState());
      expect(tray.menus.length, 1);

      // Joining voice adds Mute / Deafen / Disconnect Voice items.
      await service.updateVoiceState(
        const DesktopTrayVoiceState(isConnected: true, selfMute: false),
      );
      expect(tray.menus.length, 2);
      expect(
        tray.menus.last.items!.map((i) => i.key),
        containsAll([
          trayMenuVoiceMuteKey,
          trayMenuVoiceDeafenKey,
          trayMenuVoiceDisconnectKey,
        ]),
      );

      // Clicking voice items invokes their callbacks.
      await service.handleTrayMenuItemClick(
        MenuItem.checkbox(
          key: trayMenuVoiceMuteKey,
          label: 'Mute',
          checked: false,
        ),
      );
      await service.handleTrayMenuItemClick(
        MenuItem.checkbox(
          key: trayMenuVoiceDeafenKey,
          label: 'Deafen',
          checked: false,
        ),
      );
      await service.handleTrayMenuItemClick(
        MenuItem(key: trayMenuVoiceDisconnectKey, label: 'Disconnect Voice'),
      );
      expect(muteClicks, 1);
      expect(deafenClicks, 1);
      expect(disconnectClicks, 1);
    });

    test('setup() is idempotent and does not register duplicate listeners', () async {
      final tray = _FakeTrayDriver();
      final window = _FakeWindowDriver();
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.windows,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isTrue);
      expect(await service.setup(), isTrue);
      expect(tray.listeners.length, 1);
      expect(window.listeners.length, 1);
    });
  });

  group('non-desktop platforms (iOS, Android, Web)', () {
    test('all tray and window operations are strict no-ops', () async {
      final tray = _FakeTrayDriver();
      final window = _FakeWindowDriver();
      final service = DesktopTrayService(
        platform: DesktopTrayPlatform.unsupported,
        trayDriver: tray,
        windowDriver: window,
      );

      expect(await service.setup(), isFalse);
      expect(service.isActive, isFalse);
      await service.updateVoiceState(
        const DesktopTrayVoiceState(isConnected: true),
      );
      await service.restoreWindow();
      await service.quit();

      expect(tray.iconPath, isNull);
      expect(tray.menus, isEmpty);
      expect(tray.destroyCalls, 0);
      expect(window.showCalls, 0);
      expect(window.hideCalls, 0);
      expect(window.closeCalls, 0);
      expect(window.destroyCalls, 0);
      expect(window.preventCloseHistory, isEmpty);
    });
  });
}
