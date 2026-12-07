import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/voice/models/global_hotkey.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend_channel.dart';
import 'package:bonfire/features/voice/services/global_hotkey_backend_windows.dart';
import 'package:bonfire/features/voice/utils/hotkey_keycode_map.dart';
import 'package:bonfire/features/voice/utils/voice_logic.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('hotkey keycode mapping', () {
    test('maps common USB HID usages to Windows, macOS, and Linux X11 codes', () {
      // Backquote (`)
      expect(windowsScanCodeForHid(kDefaultPushToTalkKey), 41);
      expect(macOsKeyCodeForHid(kDefaultPushToTalkKey), 0x32);
      expect(linuxX11KeyCodeForHid(kDefaultPushToTalkKey), 0x31);

      // Letters M and D (defaults for Mute and Deafen)
      expect(
        windowsScanCodeForHid(PhysicalKeyboardKey.keyM.usbHidUsage),
        isNotNull,
      );
      expect(
        macOsKeyCodeForHid(PhysicalKeyboardKey.keyM.usbHidUsage),
        isNotNull,
      );
      expect(
        linuxX11KeyCodeForHid(PhysicalKeyboardKey.keyM.usbHidUsage),
        isNotNull,
      );
      expect(
        windowsScanCodeForHid(PhysicalKeyboardKey.keyD.usbHidUsage),
        isNotNull,
      );
      expect(
        macOsKeyCodeForHid(PhysicalKeyboardKey.keyD.usbHidUsage),
        isNotNull,
      );
      expect(
        linuxX11KeyCodeForHid(PhysicalKeyboardKey.keyD.usbHidUsage),
        isNotNull,
      );

      // Left / right modifiers
      expect(
        linuxX11KeyCodeForHid(PhysicalKeyboardKey.controlLeft.usbHidUsage),
        0x25,
      );
      expect(
        linuxX11KeyCodeForHid(PhysicalKeyboardKey.controlRight.usbHidUsage),
        0x69,
      );
      expect(
        macOsKeyCodeForHid(PhysicalKeyboardKey.metaLeft.usbHidUsage),
        0x37,
      );

      // Unknown usage returns null
      expect(windowsScanCodeForHid(0x99999999), isNull);
      expect(macOsKeyCodeForHid(0x99999999), isNull);
      expect(linuxX11KeyCodeForHid(0x99999999), isNull);
    });

    test('formats Wayland XDG GlobalShortcuts preferred_trigger strings', () {
      expect(xdgKeysymForHid(kDefaultPushToTalkKey), 'grave');
      expect(xdgKeysymForHid(PhysicalKeyboardKey.keyM.usbHidUsage), 'm');
      expect(xdgKeysymForHid(PhysicalKeyboardKey.digit0.usbHidUsage), '0');
      expect(xdgKeysymForHid(PhysicalKeyboardKey.f9.usbHidUsage), 'F9');
      expect(xdgKeysymForHid(PhysicalKeyboardKey.f13.usbHidUsage), 'F13');
      expect(xdgKeysymForHid(PhysicalKeyboardKey.space.usbHidUsage), 'space');
      expect(xdgKeysymForHid(0x99999999), isNull);

      expect(
        xdgShortcutTriggerFor(defaultMuteHotkey(macOS: false)),
        'CTRL+SHIFT+m',
      );
      expect(
        xdgShortcutTriggerFor(defaultDeafenHotkey(macOS: true)),
        'SHIFT+LOGO+d',
      );
      expect(xdgShortcutTriggerFor(const GlobalHotkeyChord.unbound()), isNull);
    });

    test('GlobalHotkeyChord formats labels, matches modifiers, and serializes', () {
      final winChord = defaultMuteHotkey(macOS: false);
      expect(winChord.label, 'Ctrl+Shift+M');
      expect(
        winChord.matchesModifiers(
          control: true,
          shift: true,
          alt: false,
          meta: false,
        ),
        isTrue,
      );
      expect(
        winChord.matchesModifiers(
          control: true,
          shift: true,
          alt: true,
          meta: false,
        ),
        isFalse,
      );

      final macChord = defaultDeafenHotkey(macOS: true);
      expect(macChord.label, '⇧⌘D');

      expect(GlobalHotkeyChord.fromJson(winChord.toJson()), winChord);
      expect(
        GlobalHotkeyChord.fromJson(const GlobalHotkeyChord.unbound().toJson()),
        const GlobalHotkeyChord.unbound(),
      );
      expect(GlobalHotkeyChord.fromJson(null), isNull);
      expect(GlobalHotkeyChord.fromJson({'usbHidUsage': -1}), isNull);
    });

    test('AccordSettings persists voice hotkey settings and resolves defaults', () {
      const defaults = AccordSettings();
      expect(defaults.pushToTalk, isFalse);
      expect(defaults.pushToTalkKey, kDefaultPushToTalkKey);
      expect(defaults.effectiveMuteHotkey(), defaultMuteHotkey());
      expect(defaults.effectiveDeafenHotkey(macOS: true), defaultDeafenHotkey(macOS: true));

      final customMute = GlobalHotkeyChord(
        usbHidUsage: PhysicalKeyboardKey.f9.usbHidUsage,
        label: 'F9',
      );
      final configured = defaults.copyWith(
        pushToTalk: true,
        pushToTalkKey: PhysicalKeyboardKey.keyV.usbHidUsage,
        pushToTalkKeyLabel: 'V',
        muteHotkey: customMute,
        deafenHotkey: const GlobalHotkeyChord.unbound(),
      );
      final restored = AccordSettings.fromJson(configured.toJson());
      expect(restored.pushToTalk, isTrue);
      expect(restored.pushToTalkKey, PhysicalKeyboardKey.keyV.usbHidUsage);
      expect(restored.pushToTalkKeyLabel, 'V');
      expect(restored.effectiveMuteHotkey(), customMute);
      expect(restored.effectiveDeafenHotkey(), isNull);
    });

    test('micTransmits gates audio in push-to-talk without overriding mute', () {
      expect(
        micTransmits(micWanted: true, pushToTalk: false, pttPressed: false),
        isTrue,
      );
      expect(
        micTransmits(micWanted: false, pushToTalk: false, pttPressed: true),
        isFalse,
      );
      expect(
        micTransmits(micWanted: true, pushToTalk: true, pttPressed: false),
        isFalse,
      );
      expect(
        micTransmits(micWanted: true, pushToTalk: true, pttPressed: true),
        isTrue,
      );
      expect(
        micTransmits(micWanted: false, pushToTalk: true, pttPressed: true),
        isFalse,
      );
    });
  });

  group('WindowsGlobalHotkeyBackend', () {
    test('reports PTT press/release and exact chord triggers', () async {
      final heldVks = <int>{};
      final events = <GlobalHotkeyEvent>[];
      final backend = WindowsGlobalHotkeyBackend(
        supported: true,
        // Long interval so only explicit `pollNow()` samples run here.
        interval: const Duration(hours: 1),
        virtualKeyFor: (usage) {
          if (usage == kDefaultPushToTalkKey) return 0xC0;
          if (usage == PhysicalKeyboardKey.keyM.usbHidUsage) return 0x4D;
          if (usage == PhysicalKeyboardKey.keyD.usbHidUsage) return 0x44;
          return null;
        },
        isDown: heldVks.contains,
      );
      final sub = backend.events.listen(events.add);

      Future<void> sample() async {
        backend.pollNow();
        await Future<void>.microtask(() {});
      }

      try {
        final status = await backend.start(
          GlobalHotkeyConfig(
            pushToTalkUsage: kDefaultPushToTalkKey,
            toggleMute: defaultMuteHotkey(macOS: false),
            toggleDeafen: defaultDeafenHotkey(macOS: false),
          ),
        );
        expect(status.isAvailable, isTrue);
        expect(status.backend, GlobalHotkeyBackendKind.windows);
        expect(backend.isActive, isTrue);
        expect(backend.watchesPushToTalk, isTrue);
        expect(backend.watchesVoiceChords, isTrue);

        // PTT hold across multiple samples emits once; release emits false.
        heldVks.add(0xC0);
        await sample();
        await sample();
        heldVks.remove(0xC0);
        await sample();
        expect(events, [
          const GlobalHotkeyEvent(
            action: GlobalVoiceAction.pushToTalk,
            pressed: true,
          ),
          const GlobalHotkeyEvent(
            action: GlobalVoiceAction.pushToTalk,
            pressed: false,
          ),
        ]);
        events.clear();

        // M alone and Ctrl+M do not fire Ctrl+Shift+M.
        heldVks.add(0x4D);
        await sample();
        heldVks.add(WindowsGlobalHotkeyBackend.vkControl);
        await sample();
        expect(events, isEmpty);

        // Adding Shift completes Ctrl+Shift+M and fires once even while held.
        heldVks.add(WindowsGlobalHotkeyBackend.vkShift);
        await sample();
        await sample();
        expect(events, [
          const GlobalHotkeyEvent(
            action: GlobalVoiceAction.toggleMute,
            pressed: true,
          ),
        ]);

        // Adding Alt while re-pressing M prevents match (exact modifiers only).
        heldVks.remove(0x4D);
        await sample();
        heldVks.add(WindowsGlobalHotkeyBackend.vkMenu);
        heldVks.add(0x4D);
        await sample();
        expect(events, hasLength(1));

        // Removing Alt and pressing D fires toggleDeafen.
        heldVks.remove(WindowsGlobalHotkeyBackend.vkMenu);
        heldVks.remove(0x4D);
        heldVks.add(0x44);
        await sample();
        expect(
          events.last,
          const GlobalHotkeyEvent(
            action: GlobalVoiceAction.toggleDeafen,
            pressed: true,
          ),
        );

        await backend.stop();
        expect(backend.isActive, isFalse);
        expect(backend.watchesPushToTalk, isFalse);
        expect(backend.watchesVoiceChords, isFalse);
      } finally {
        await sub.cancel();
        await backend.dispose();
      }
    });

    test('polls periodically on its timer and stops cleanly', () async {
      var held = false;
      final backend = WindowsGlobalHotkeyBackend(
        supported: true,
        interval: const Duration(milliseconds: 5),
        virtualKeyFor: (usage) => usage == kDefaultPushToTalkKey ? 0xC0 : null,
        isDown: (vk) => vk == 0xC0 && held,
      );
      try {
        await backend.start(
          const GlobalHotkeyConfig(pushToTalkUsage: kDefaultPushToTalkKey),
        );
        final firstEvent = backend.events.first.timeout(
          const Duration(seconds: 2),
        );
        held = true;
        expect(
          await firstEvent,
          const GlobalHotkeyEvent(
            action: GlobalVoiceAction.pushToTalk,
            pressed: true,
          ),
        );
        await backend.stop();
        expect(backend.isActive, isFalse);
      } finally {
        await backend.dispose();
      }
    });

    test('handles unsupported host and unmapped keys cleanly', () async {
      final unsupported = WindowsGlobalHotkeyBackend(
        supported: false,
        virtualKeyFor: (_) => 0x4D,
        isDown: (_) => false,
      );
      final status = await unsupported.start(
        GlobalHotkeyConfig(pushToTalkUsage: kDefaultPushToTalkKey),
      );
      expect(status.availability, GlobalHotkeyAvailability.unsupported);
      expect(unsupported.isActive, isFalse);
      await unsupported.dispose();

      final unmapped = WindowsGlobalHotkeyBackend(
        supported: true,
        virtualKeyFor: (_) => null,
        isDown: (_) => false,
      );
      await unmapped.start(
        GlobalHotkeyConfig(pushToTalkUsage: 0x123456),
      );
      expect(unmapped.isActive, isFalse);
      await unmapped.dispose();
    });
  });

  group('MacOsGlobalHotkeyBackend', () {
    const channel = MethodChannel('com.daccord.app/test_macos_hotkeys');
    final calls = <MethodCall>[];

    tearDown(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('surfaces Input Monitoring permissionRequired and degrades safely', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'checkStatus':
                return <String, Object?>{
                  'backend': 'macos',
                  'available': false,
                  'permissionGranted': false,
                  'detail': 'Enable Input Monitoring.',
                };
              case 'start':
                return <String, Object?>{
                  'started': false,
                  'permissionGranted': false,
                  'watchesPushToTalk': false,
                  'watchesVoiceChords': false,
                };
              case 'requestPermission':
                return false;
              case 'openPermissionSettings':
                return true;
              case 'stop':
                return null;
            }
            return null;
          });

      final backend = MacOsGlobalHotkeyBackend(channel: channel);
      final check = await backend.checkStatus();
      expect(check.availability, GlobalHotkeyAvailability.permissionRequired);
      expect(check.backend, GlobalHotkeyBackendKind.macos);

      final start = await backend.start(
        GlobalHotkeyConfig(
          pushToTalkUsage: kDefaultPushToTalkKey,
          toggleMute: defaultMuteHotkey(macOS: true),
        ),
      );
      expect(start.needsPermission, isTrue);
      expect(backend.isActive, isFalse);
      expect(backend.watchesPushToTalk, isFalse);
      expect(backend.watchesVoiceChords, isFalse);

      expect(await backend.requestPermission(), isFalse);
      expect(await backend.openPermissionSettings(), isTrue);

      await backend.dispose();
    });

    test('starts watcher when granted and forwards native hotkey events', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'start') {
              return <String, Object?>{
                'started': true,
                'permissionGranted': true,
                'watchesPushToTalk': true,
                'watchesVoiceChords': true,
              };
            }
            return null;
          });

      final backend = MacOsGlobalHotkeyBackend(channel: channel);
      final received = <GlobalHotkeyEvent>[];
      final sub = backend.events.listen(received.add);

      final status = await backend.start(
        GlobalHotkeyConfig(
          pushToTalkUsage: kDefaultPushToTalkKey,
          toggleMute: defaultMuteHotkey(macOS: true),
          toggleDeafen: defaultDeafenHotkey(macOS: true),
        ),
      );
      expect(status.isAvailable, isTrue);
      expect(backend.isActive, isTrue);
      expect(backend.watchesPushToTalk, isTrue);
      expect(backend.watchesVoiceChords, isTrue);

      // Verify translated macOS keycodes were sent to Swift.
      final startArgs = calls.first.arguments as Map<Object?, Object?>;
      expect(startArgs['pushToTalkKeyCode'], 0x32);
      final chords = startArgs['chords'] as List<Object?>;
      expect(chords, hasLength(2));

      // Simulate native Swift channel pushing events back to Dart.
      final codec = const StandardMethodCodec();
      Future<void> emitNative(String action, bool pressed) async {
        final data = codec.encodeMethodCall(
          MethodCall('onHotkeyEvent', {'action': action, 'pressed': pressed}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, data, (_) {});
      }

      await emitNative('pushToTalk', true);
      await emitNative('pushToTalk', false);
      await emitNative('toggleMute', true);
      await emitNative('toggleDeafen', true);
      await Future<void>.microtask(() {});

      expect(received, [
        const GlobalHotkeyEvent(
          action: GlobalVoiceAction.pushToTalk,
          pressed: true,
        ),
        const GlobalHotkeyEvent(
          action: GlobalVoiceAction.pushToTalk,
          pressed: false,
        ),
        const GlobalHotkeyEvent(
          action: GlobalVoiceAction.toggleMute,
          pressed: true,
        ),
        const GlobalHotkeyEvent(
          action: GlobalVoiceAction.toggleDeafen,
          pressed: true,
        ),
      ]);

      await backend.stop();
      expect(backend.isActive, isFalse);
      expect(calls.any((c) => c.method == 'stop'), isTrue);

      await sub.cancel();
      await backend.dispose();
    });

    test('degrades cleanly on MissingPluginException', () async {
      final backend = MacOsGlobalHotkeyBackend(channel: channel);
      final status = await backend.checkStatus();
      expect(status.availability, GlobalHotkeyAvailability.unsupported);
      expect(backend.isActive, isFalse);
      await backend.dispose();
    });
  });

  group('LinuxGlobalHotkeyBackend', () {
    const channel = MethodChannel('com.daccord.app/test_linux_hotkeys');
    final calls = <MethodCall>[];

    tearDown(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('supports X11 backend and forwards key events', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'checkStatus') {
              return <String, Object?>{
                'backend': 'linuxX11',
                'availability': 'available',
                'detail': 'Using X11 global key monitoring.',
              };
            }
            if (call.method == 'start') {
              return <String, Object?>{
                'backend': 'linuxX11',
                'availability': 'available',
                'started': true,
                'watchesPushToTalk': true,
                'watchesVoiceChords': true,
              };
            }
            return null;
          });

      final backend = LinuxGlobalHotkeyBackend(channel: channel);
      final check = await backend.checkStatus();
      expect(check.isAvailable, isTrue);
      expect(check.backend, GlobalHotkeyBackendKind.linuxX11);
      expect(backend.kind, GlobalHotkeyBackendKind.linuxX11);

      final received = <GlobalHotkeyEvent>[];
      final sub = backend.events.listen(received.add);

      final start = await backend.start(
        GlobalHotkeyConfig(
          pushToTalkUsage: kDefaultPushToTalkKey,
          toggleMute: defaultMuteHotkey(macOS: false),
        ),
      );
      expect(start.isAvailable, isTrue);
      expect(backend.isActive, isTrue);

      final startArgs =
          calls.firstWhere((c) => c.method == 'start').arguments
              as Map<Object?, Object?>;
      final ptt = startArgs['pushToTalk'] as Map<Object?, Object?>;
      expect(ptt['x11KeyCode'], 0x31);
      expect(ptt['trigger'], 'grave');

      final codec = const StandardMethodCodec();
      final data = codec.encodeMethodCall(
        const MethodCall('onHotkeyEvent', {
          'action': 'toggleMute',
          'pressed': true,
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(channel.name, data, (_) {});
      await Future<void>.microtask(() {});

      expect(received, [
        const GlobalHotkeyEvent(
          action: GlobalVoiceAction.toggleMute,
          pressed: true,
        ),
      ]);

      await backend.stop();
      expect(backend.isActive, isFalse);
      await sub.cancel();
      await backend.dispose();
    });

    test('reports Wayland portalUnavailable cleanly and stays inactive', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'checkStatus') {
              return <String, Object?>{
                'backend': 'linuxWaylandPortal',
                'availability': 'portalUnavailable',
                'detail': 'Compositor lacks GlobalShortcuts portal.',
              };
            }
            if (call.method == 'start') {
              return <String, Object?>{
                'backend': 'linuxWaylandPortal',
                'availability': 'portalUnavailable',
                'started': false,
                'watchesPushToTalk': false,
                'watchesVoiceChords': false,
                'detail': 'Compositor lacks GlobalShortcuts portal.',
              };
            }
            return null;
          });

      final backend = LinuxGlobalHotkeyBackend(channel: channel);
      final check = await backend.checkStatus();
      expect(check.isPortalUnavailable, isTrue);
      expect(check.backend, GlobalHotkeyBackendKind.linuxWaylandPortal);

      final start = await backend.start(
        GlobalHotkeyConfig(toggleMute: defaultMuteHotkey(macOS: false)),
      );
      expect(start.isPortalUnavailable, isTrue);
      expect(backend.isActive, isFalse);
      expect(backend.watchesVoiceChords, isFalse);

      await backend.dispose();
    });
  });

  group('NoopGlobalHotkeyBackend', () {
    test('stays inactive and unsupported across lifecycle calls', () async {
      final backend = NoopGlobalHotkeyBackend(detail: 'Web browser');
      expect(backend.kind, GlobalHotkeyBackendKind.noop);
      final status = await backend.checkStatus();
      expect(status.availability, GlobalHotkeyAvailability.unsupported);
      expect(status.detail, 'Web browser');
      final started = await backend.start(
        GlobalHotkeyConfig(pushToTalkUsage: kDefaultPushToTalkKey),
      );
      expect(started.availability, GlobalHotkeyAvailability.unsupported);
      expect(backend.isActive, isFalse);
      await backend.stop();
      await backend.dispose();
    });
  });
}
