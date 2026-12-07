import 'package:bonfire/features/settings/models/accord_settings.dart';
import 'package:bonfire/features/settings/models/custom_keybind.dart';
import 'package:bonfire/features/spaces/models/space_folder.dart';
import 'package:bonfire/features/voice/utils/afk_logic.dart';
import 'package:bonfire/shared/models/server_entity_key.dart';
import 'package:bonfire/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AccordSettings round-trip', () {
    test('toJson -> fromJson preserves every field', () {
      final settings = AccordSettings(
        themePreset: AppThemePreset.nord,
        accentColor: 0xFF00FF00,
        notificationsEnabled: false,
        suppressEveryone: true,
        soundsEnabled: false,
        sfxVolume: 0.42,
        disabledSounds: const ['message_sent', 'mute'],
        reducedMotion: true,
        uiScale: 1.2,
        uiSaturation: 0.6,
        recentEmoji: ['😀', 'party:123'],
        masterServerUrl: 'https://master.example.com',
        mutedSpaces: [
          ServerEntityKey('server', 'space-1').encoded,
          ServerEntityKey('server', 'space-2').encoded,
        ],
        hiddenSpaces: [ServerEntityKey('server', 'space-3').encoded],
      );

      final restored = AccordSettings.fromJson(settings.toJson());

      expect(restored.themePreset, AppThemePreset.nord);
      expect(restored.accentColor, 0xFF00FF00);
      expect(restored.notificationsEnabled, isFalse);
      expect(restored.suppressEveryone, isTrue);
      expect(restored.soundsEnabled, isFalse);
      expect(restored.sfxVolume, 0.42);
      expect(restored.disabledSounds, ['message_sent', 'mute']);
      expect(restored.isSoundEnabled('message_sent'), isFalse);
      expect(restored.isSoundEnabled('message_received'), isTrue);
      expect(restored.reducedMotion, isTrue);
      expect(restored.uiScale, 1.2);
      expect(restored.uiSaturation, 0.6);
      expect(restored.recentEmoji, ['😀', 'party:123']);
      expect(restored.masterServerUrl, 'https://master.example.com');
      expect(restored.mutedSpaces, settings.mutedSpaces);
      expect(restored.hiddenSpaces, settings.hiddenSpaces);
      expect(restored.isSpaceMuted('server', 'space-1'), isTrue);
    });

    test('a null accentColor round-trips as null', () {
      const settings = AccordSettings();
      expect(settings.toJson()['accentColor'], isNull);
      expect(AccordSettings.fromJson(settings.toJson()).accentColor, isNull);
    });
  });

  test('embed visibility is local, defaults on and survives persistence', () {
    expect(AccordSettings.fromJson(const {}).showEmbeds, isTrue);
    final hidden = const AccordSettings().copyWith(showEmbeds: false);
    expect(AccordSettings.fromJson(hidden.toJson()).showEmbeds, isFalse);
    expect(hidden.copyWith(compactMode: true).showEmbeds, isFalse);
  });

  group('AccordSettings.fromJson defaults', () {
    test('an empty map applies all documented defaults', () {
      final settings = AccordSettings.fromJson(const {});
      expect(settings.themePreset, AppThemePreset.dark);
      expect(settings.accentColor, isNull);
      expect(settings.notificationsEnabled, isTrue);
      expect(settings.suppressEveryone, isFalse);
      expect(settings.soundsEnabled, isTrue);
      expect(settings.sfxVolume, 1.0);
      expect(settings.disabledSounds, isEmpty);
      expect(settings.reducedMotion, isFalse);
      expect(settings.uiScale, 1.0);
      expect(settings.uiSaturation, 1.0);
      expect(settings.recentEmoji, isEmpty);
      expect(settings.masterServerUrl, AccordSettings.defaultMasterServerUrl);
      expect(settings.convertEmoticons, isTrue);
    });

    test('voice AFK settings default on, at the documented timeout', () {
      final settings = AccordSettings.fromJson(const {});
      expect(settings.voiceAfkTimeoutMinutes, defaultAfkTimeoutMinutes);
      expect(settings.voiceAfkAutoMove, isTrue);
    });

    test('voice AFK settings round-trip', () {
      const settings = AccordSettings(
        voiceAfkTimeoutMinutes: 0,
        voiceAfkAutoMove: false,
      );
      final restored = AccordSettings.fromJson(settings.toJson());
      expect(restored.voiceAfkTimeoutMinutes, 0);
      expect(restored.voiceAfkAutoMove, isFalse);
    });

    test('push-to-talk settings default off on backquote and round-trip', () {
      final defaults = AccordSettings.fromJson(const {});
      expect(defaults.pushToTalk, isFalse);
      expect(defaults.pushToTalkKey, AccordSettings.defaultPushToTalkKey);
      expect(
        defaults.pushToTalkKeyLabel,
        AccordSettings.defaultPushToTalkKeyLabel,
      );

      const custom = AccordSettings(
        pushToTalk: true,
        pushToTalkKey: 0x00070019,
        pushToTalkKeyLabel: 'V',
      );
      final restored = AccordSettings.fromJson(custom.toJson());
      expect(restored.pushToTalk, isTrue);
      expect(restored.pushToTalkKey, 0x00070019);
      expect(restored.pushToTalkKeyLabel, 'V');
    });

    test('a blank pushToTalkKeyLabel falls back to the default label', () {
      final restored = AccordSettings.fromJson(const {
        'pushToTalkKeyLabel': '   ',
      });
      expect(
        restored.pushToTalkKeyLabel,
        AccordSettings.defaultPushToTalkKeyLabel,
      );
    });

    test('voice audio processing and quality settings default cleanly', () {
      final settings = AccordSettings.fromJson(const {});
      expect(settings.voiceNoiseSuppression, isTrue);
      expect(settings.voiceEchoCancellation, isTrue);
      expect(settings.voiceAutoGainControl, isTrue);
      expect(settings.voiceHighQualityAudio, isFalse);
    });

    test('voice audio processing and quality settings round-trip and survive '
        'unrelated copyWith', () {
      const settings = AccordSettings(
        voiceNoiseSuppression: false,
        voiceEchoCancellation: false,
        voiceAutoGainControl: false,
        voiceHighQualityAudio: true,
      );
      final restored = AccordSettings.fromJson(settings.toJson());
      expect(restored.voiceNoiseSuppression, isFalse);
      expect(restored.voiceEchoCancellation, isFalse);
      expect(restored.voiceAutoGainControl, isFalse);
      expect(restored.voiceHighQualityAudio, isTrue);

      final updated = restored.copyWith(inputVolume: 75);
      expect(updated.voiceNoiseSuppression, isFalse);
      expect(updated.voiceEchoCancellation, isFalse);
      expect(updated.voiceAutoGainControl, isFalse);
      expect(updated.voiceHighQualityAudio, isTrue);
    });

    test('convertEmoticons round-trips when turned off', () {
      const settings = AccordSettings(convertEmoticons: false);
      expect(settings.toJson()['convertEmoticons'], isFalse);
      expect(
        AccordSettings.fromJson(settings.toJson()).convertEmoticons,
        isFalse,
      );
    });

    test('convertEmoticons defaults to true for settings saved before it '
        'existed', () {
      expect(AccordSettings.fromJson(const {}).convertEmoticons, isTrue);
    });

    test('emojiSkinTone defaults to 0, round-trips, and clamps out-of-range', () {
      expect(AccordSettings.fromJson(const {}).emojiSkinTone, 0);
      const toned = AccordSettings(emojiSkinTone: 4);
      expect(toned.toJson()['emojiSkinTone'], 4);
      expect(AccordSettings.fromJson(toned.toJson()).emojiSkinTone, 4);
      expect(AccordSettings.fromJson(const {'emojiSkinTone': -2}).emojiSkinTone, 0);
      expect(AccordSettings.fromJson(const {'emojiSkinTone': 9}).emojiSkinTone, 5);
    });

    test('a partial map keeps provided values and defaults the rest', () {
      final settings = AccordSettings.fromJson(const {
        'notificationsEnabled': false,
        'sfxVolume': 0.25,
      });
      expect(settings.notificationsEnabled, isFalse);
      expect(settings.sfxVolume, 0.25);
      // Untouched fields fall back to defaults.
      expect(settings.suppressEveryone, isFalse);
      expect(settings.soundsEnabled, isTrue);
      expect(settings.recentEmoji, isEmpty);
    });

    test('a blank/whitespace masterServerUrl falls back to the default', () {
      expect(
        AccordSettings.fromJson(const {
          'masterServerUrl': '   ',
        }).masterServerUrl,
        AccordSettings.defaultMasterServerUrl,
      );
      expect(
        AccordSettings.fromJson(const {'masterServerUrl': ''}).masterServerUrl,
        AccordSettings.defaultMasterServerUrl,
      );
    });

    test('an integer sfxVolume is coerced to double', () {
      final settings = AccordSettings.fromJson(const {'sfxVolume': 1});
      expect(settings.sfxVolume, 1.0);
      expect(settings.sfxVolume, isA<double>());
    });

    test('uiSaturation and uiScale clamp out-of-range persisted values', () {
      expect(
        AccordSettings.fromJson(const {'uiSaturation': 2.5}).uiSaturation,
        1.0,
      );
      expect(
        AccordSettings.fromJson(const {'uiSaturation': -0.5}).uiSaturation,
        0.0,
      );
      expect(
        AccordSettings.fromJson(const {'uiSaturation': 0}).uiSaturation,
        0.0,
      );
      expect(
        AccordSettings.fromJson(const {'uiScale': 5.0}).uiScale,
        AccordSettings.maxUiScale,
      );
      expect(
        AccordSettings.fromJson(const {'uiScale': 0.1}).uiScale,
        AccordSettings.minUiScale,
      );
    });

    test('disabledSounds ignores non-string entries on load', () {
      final settings = AccordSettings.fromJson(const {
        'disabledSounds': ['mute', 42, null, 'ringtone'],
      });
      expect(settings.disabledSounds, ['mute', 'ringtone']);
    });
  });

  group('AccordSettings screen-share quality', () {
    test('defaults are motion-friendly and independent of the camera', () {
      const settings = AccordSettings();
      // Camera stays where it was: 720p30.
      expect(settings.videoDimensions, (1280, 720));
      expect(settings.videoFps, 30);
      // Screen share gets its own, 60 fps ladder (0 = 480p, 1 = 720p default).
      expect(settings.screenShareResolution, 1);
      expect(settings.screenShareDimensions, (1280, 720));
      expect(settings.screenShareFps, 60);
      expect(settings.screenShareMotionPriority, isTrue);
      expect(settings.screenShareAudio, isTrue);
    });

    test('installs saved before the setting existed get the new defaults, '
        'not the camera values', () {
      // A pre-#151 settings blob: camera tuned down, no screen-share keys.
      final settings = AccordSettings.fromJson(const {
        'videoResolution': 0,
        'videoFps': 15,
      });
      expect(settings.videoResolution, 0);
      expect(settings.videoFps, 15);
      expect(
        settings.screenShareResolution,
        AccordSettings.defaultScreenShareResolution,
      );
      expect(settings.screenShareFps, AccordSettings.defaultScreenShareFps);
      expect(settings.screenShareMotionPriority, isTrue);
    });

    test('round-trips through toJson/fromJson', () {
      const settings = AccordSettings(
        screenShareResolution: 2,
        screenShareFps: 30,
        screenShareMotionPriority: false,
      );
      final restored = AccordSettings.fromJson(settings.toJson());
      expect(restored.screenShareResolution, 2);
      expect(restored.screenShareFps, 30);
      expect(restored.screenShareMotionPriority, isFalse);
    });

    test('480p and 4K presets map to expected dimensions and bitrates', () {
      const p480 = AccordSettings(screenShareResolution: 0);
      expect(p480.screenShareDimensions, (854, 480));
      expect(p480.screenShareBitrate, 1500000);
      expect(AccordSettings.screenShareResolutionLabels[0], '480p');

      const p2160 = AccordSettings(screenShareResolution: 4);
      expect(p2160.screenShareDimensions, (3840, 2160));
      expect(p2160.screenShareBitrate, 16000000);
      expect(AccordSettings.screenShareResolutionLabels[4], contains('2160p'));
    });

    test('a quality saved on the old 720p-first ladder keeps its size', () {
      // Old index 0 was 720p -> new index 1; old index 1 was 1080p -> new 2.
      final old720 = AccordSettings.fromJson(const {'screenShareResolution': 0});
      expect(old720.screenShareResolution, 1);
      expect(old720.screenShareDimensions, (1280, 720));

      final old1080 = AccordSettings.fromJson(const {
        'screenShareResolution': 1,
      });
      expect(old1080.screenShareResolution, 2);
      expect(old1080.screenShareDimensions, (1920, 1080));

      // New key takes precedence over legacy key when both exist.
      final migrated = AccordSettings.fromJson(const {
        'screenShareQuality': 0,
        'screenShareResolution': 2,
      });
      expect(migrated.screenShareResolution, 0);
      expect(migrated.screenShareDimensions, (854, 480));
    });

    test('screen share audio defaults on and round-trips', () {
      expect(const AccordSettings().screenShareAudio, isTrue);
      expect(AccordSettings.fromJson(const {}).screenShareAudio, isTrue);
      const off = AccordSettings(screenShareAudio: false);
      expect(AccordSettings.fromJson(off.toJson()).screenShareAudio, isFalse);
      expect(
        const AccordSettings().copyWith(screenShareAudio: false).screenShareAudio,
        isFalse,
      );
    });

    test('an out-of-range persisted resolution is clamped', () {
      expect(
        AccordSettings.fromJson(const {
          'screenShareQuality': 99,
        }).screenShareResolution,
        AccordSettings.screenShareResolutionLabels.length - 1,
      );
      expect(
        AccordSettings.fromJson(const {
          'screenShareQuality': -3,
        }).screenShareResolution,
        0,
      );
      expect(
        AccordSettings.fromJson(const {
          'screenShareResolution': 99,
        }).screenShareResolution,
        AccordSettings.screenShareResolutionLabels.length - 1,
      );
    });

    test('an unsupported persisted frame rate falls back to the default', () {
      expect(
        AccordSettings.fromJson(const {'screenShareFps': 7}).screenShareFps,
        AccordSettings.defaultScreenShareFps,
      );
      expect(
        AccordSettings.fromJson(const {'screenShareFps': 30}).screenShareFps,
        30,
      );
    });

    test('dimensions follow the resolution index', () {
      expect(
        const AccordSettings(screenShareResolution: 0).screenShareDimensions,
        (854, 480),
      );
      expect(
        const AccordSettings(screenShareResolution: 1).screenShareDimensions,
        (1280, 720),
      );
      expect(
        const AccordSettings(screenShareResolution: 2).screenShareDimensions,
        (1920, 1080),
      );
      expect(
        const AccordSettings(screenShareResolution: 3).screenShareDimensions,
        (2560, 1440),
      );
      expect(
        const AccordSettings(screenShareResolution: 4).screenShareDimensions,
        (3840, 2160),
      );
    });

    test('bitrate ceilings sit in the live-streaming range for 60 fps', () {
      const p480 = AccordSettings(screenShareResolution: 0);
      const p720 = AccordSettings(screenShareResolution: 1);
      const p1080 = AccordSettings(screenShareResolution: 2);
      const p1440 = AccordSettings(screenShareResolution: 3);
      const p2160 = AccordSettings(screenShareResolution: 4);
      expect(p480.screenShareBitrate, 1500000);
      expect(p720.screenShareBitrate, 3000000);
      expect(p1080.screenShareBitrate, 6000000);
      expect(p1440.screenShareBitrate, 9000000);
      expect(p2160.screenShareBitrate, 16000000);
      // And well clear of the camera presets they used to inherit.
      expect(p720.screenShareBitrate, greaterThan(p720.videoBitrate));
    });

    test('bitrate scales down sub-linearly with frame rate', () {
      const base = AccordSettings(screenShareResolution: 1);
      const at30 = AccordSettings(screenShareResolution: 1, screenShareFps: 30);
      const at15 = AccordSettings(screenShareResolution: 1, screenShareFps: 15);
      expect(at30.screenShareBitrate, 2100000);
      expect(at15.screenShareBitrate, 1500000);
      // Halving fps must not halve the budget.
      expect(
        at30.screenShareBitrate,
        greaterThan(base.screenShareBitrate ~/ 2),
      );
    });

    test('copyWith updates the screen-share fields independently', () {
      const base = AccordSettings();
      final next = base.copyWith(
        screenShareResolution: 1,
        screenShareFps: 30,
        screenShareMotionPriority: false,
      );
      expect(next.screenShareResolution, 1);
      expect(next.screenShareFps, 30);
      expect(next.screenShareMotionPriority, isFalse);
      // Camera untouched.
      expect(next.videoResolution, base.videoResolution);
      expect(next.videoFps, base.videoFps);
    });
  });

  group('AccordSettings themePreset parsing', () {
    test(
      'a null themePreset falls back to dark via AppThemePreset.fromName',
      () {
        expect(
          AccordSettings.fromJson(const {'themePreset': null}).themePreset,
          AppThemePreset.dark,
        );
      },
    );

    test('an unknown themePreset name falls back to dark', () {
      expect(
        AccordSettings.fromJson(const {'themePreset': 'sunburst'}).themePreset,
        AppThemePreset.dark,
      );
    });

    test('a known themePreset name parses to its enum value', () {
      expect(
        AccordSettings.fromJson(const {'themePreset': 'midnight'}).themePreset,
        AppThemePreset.midnight,
      );
    });
  });

  group('AccordSettings.recentEmoji coercion', () {
    test('non-string entries are coerced to String', () {
      final settings = AccordSettings.fromJson(const {
        'recentEmoji': [1, true, '😀'],
      });
      expect(settings.recentEmoji, ['1', 'true', '😀']);
    });

    test('a missing recentEmoji yields an empty list', () {
      expect(AccordSettings.fromJson(const {}).recentEmoji, isEmpty);
    });
  });

  group('AccordSettings spaceOrder and spaceFolders', () {
    test('round-trips spaceOrder', () {
      const settings = AccordSettings(spaceOrder: ['a', 'b', 'c']);
      final restored = AccordSettings.fromJson(settings.toJson());
      expect(restored.spaceOrder, ['a', 'b', 'c']);
    });

    test('missing spaceOrder defaults to empty list', () {
      final settings = AccordSettings.fromJson(const {});
      expect(settings.spaceOrder, isEmpty);
    });

    test('round-trips spaceFolders with all fields', () {
      const folder = SpaceFolder(
        id: 'f1',
        name: 'My Folder',
        color: 0xFF5865F2,
        collapsed: true,
        spaceIds: ['s1', 's2'],
      );
      const settings = AccordSettings(spaceFolders: [folder]);
      final restored = AccordSettings.fromJson(settings.toJson());
      expect(restored.spaceFolders.length, 1);
      final r = restored.spaceFolders.first;
      expect(r.id, 'f1');
      expect(r.name, 'My Folder');
      expect(r.color, 0xFF5865F2);
      expect(r.collapsed, isTrue);
      expect(r.spaceIds, ['s1', 's2']);
    });

    test('missing spaceFolders defaults to empty list', () {
      expect(AccordSettings.fromJson(const {}).spaceFolders, isEmpty);
    });
  });

  group('SpaceFolder', () {
    test('round-trips via toJson / fromJson', () {
      const folder = SpaceFolder(
        id: 'abc',
        name: 'Games',
        color: 0xFFED4245,
        collapsed: false,
        spaceIds: ['x', 'y'],
      );
      final restored = SpaceFolder.fromJson(folder.toJson());
      expect(restored.id, 'abc');
      expect(restored.name, 'Games');
      expect(restored.color, 0xFFED4245);
      expect(restored.collapsed, isFalse);
      expect(restored.spaceIds, ['x', 'y']);
    });

    test('null color round-trips as null', () {
      const folder = SpaceFolder(id: 'no-color');
      final restored = SpaceFolder.fromJson(folder.toJson());
      expect(restored.color, isNull);
    });

    test('copyWith preserves unchanged fields', () {
      const folder = SpaceFolder(
        id: 'f',
        name: 'Old',
        color: 0xFF112233,
        collapsed: false,
        spaceIds: ['a'],
      );
      final updated = folder.copyWith(name: 'New', collapsed: true);
      expect(updated.id, 'f');
      expect(updated.name, 'New');
      expect(updated.color, 0xFF112233);
      expect(updated.collapsed, isTrue);
      expect(updated.spaceIds, ['a']);
    });

    test('copyWith clearColor nulls the color', () {
      const folder = SpaceFolder(id: 'f', color: 0xFF112233);
      expect(folder.copyWith(clearColor: true).color, isNull);
    });

    test('fromJson with missing fields applies defaults', () {
      final folder = SpaceFolder.fromJson({'id': 'x'});
      expect(folder.name, '');
      expect(folder.color, isNull);
      expect(folder.collapsed, isFalse);
      expect(folder.spaceIds, isEmpty);
    });
  });

  group('AccordSettings.copyWith', () {
    const base = AccordSettings(accentColor: 0xFF112233);

    test('clearAccentColor: true nulls the accent', () {
      expect(base.copyWith(clearAccentColor: true).accentColor, isNull);
    });

    test('accentColor: x sets a new accent', () {
      expect(base.copyWith(accentColor: 0xFFAABBCC).accentColor, 0xFFAABBCC);
    });

    test(
      'clearAccentColor takes precedence over accentColor when both given',
      () {
        final result = base.copyWith(
          accentColor: 0xFFAABBCC,
          clearAccentColor: true,
        );
        expect(result.accentColor, isNull);
      },
    );

    test('omitting accent fields preserves the existing accent', () {
      expect(base.copyWith(soundsEnabled: false).accentColor, 0xFF112233);
    });

    test('other fields are updated independently', () {
      final result = base.copyWith(
        themePreset: AppThemePreset.light,
        sfxVolume: 0.5,
        recentEmoji: ['x'],
      );
      expect(result.themePreset, AppThemePreset.light);
      expect(result.sfxVolume, 0.5);
      expect(result.recentEmoji, ['x']);
      // Untouched field unchanged.
      expect(result.notificationsEnabled, isTrue);
    });
  });

  group('AccordSettings keybinds', () {
    test('defaults to empty lists when missing from json', () {
      final restored = AccordSettings.fromJson(const {});
      expect(restored.keybinds, isEmpty);
      expect(restored.disabledDefaultKeybinds, isEmpty);
    });

    test('round-trips keybinds and disabledDefaultKeybinds', () {
      const settings = AccordSettings(
        keybinds: [
          CustomKeybind(
            action: 'quickSwitcher',
            keyId: 0x70,
            physicalKey: 0x00070013,
            keyLabel: 'P',
            control: true,
          ),
        ],
        disabledDefaultKeybinds: ['quickSwitcher', 'toggleMembers'],
      );
      final restored = AccordSettings.fromJson(settings.toJson());
      expect(restored.keybinds, settings.keybinds);
      expect(
        restored.disabledDefaultKeybinds,
        settings.disabledDefaultKeybinds,
      );
    });
  });
}
